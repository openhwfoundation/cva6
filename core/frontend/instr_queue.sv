// Copyright 2018 - 2019 ETH Zurich and University of Bologna.
// Copyright 2025 Thales DIS France SAS
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Contributors:
//   Florian Zaruba, ETH Zurich - Original Author
//   Yannick Casamatta, Thales - Rewrite
//
// Description: Instruction queue, between the frontend and the decode stage
//
// Takes the instructions chosen by frontend_dispatch and hands them in
// order to id_stage: up to NrInstrQueuePushPort pushed and NrIssuePorts
// popped per cycle. The slot of an instruction is its rank in the queue; the
// slots are spread over NrInstrQueuePushPort banks (bank = slot modulo the
// number of banks), so that push port i writes bank (write pointer + i) and
// each bank has a single write port.
//
// Only the address of the oldest instruction is stored. The address of the
// next one is the predicted target of the instruction if it is predicted
// taken, else its address plus its size. The targets are kept in order in a
// small target FIFO: at most one instruction per push is predicted taken,
// since nothing after it is pushed.
//
// The fetch exception is not stored per slot: an instruction carries only
// ex_valid and takes the exception from fetch_ex_i (the oldest fetch
// exception, kept by the frontend) when it leaves; ex_pending_o tells the
// frontend that it is still referred to.

module instr_queue
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type exception_t = logic,
    parameter type branchpredict_sbe_t = logic,
    parameter type fetch_entry_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Empty the queue - FRONTEND
    input logic flush_i,

    // Push
    // Instruction is pushed - DISPATCH
    input logic [CVA6Cfg.NrInstrQueuePushPort-1:0] push_i,
    // Queue can accept an instruction on each port - DISPATCH
    output logic [CVA6Cfg.NrInstrQueuePushPort-1:0] push_ready_o,
    // No room for the target of a predicted taken instruction - DISPATCH
    output logic push_target_full_o,
    // Address of the first instruction pushed - DISPATCH
    input logic [CVA6Cfg.VLEN-1:0] push_addr_i,
    // Instruction - DISPATCH
    input logic [CVA6Cfg.NrInstrQueuePushPort-1:0][CVA6Cfg.MAX_INSTR_WIDTH-1:0] instr_i,
    // Instruction size, in fragments minus one - DISPATCH
    input logic [CVA6Cfg.NrInstrQueuePushPort-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] fragsize_m1_i,
    // Instruction comes from a block which raised an exception - DISPATCH
    input logic [CVA6Cfg.NrInstrQueuePushPort-1:0] ex_valid_i,
    // Branch prediction of each instruction - DISPATCH
    input branchpredict_sbe_t [CVA6Cfg.NrInstrQueuePushPort-1:0] branch_predict_i,

    // Fetch exception
    // Oldest fetch exception, shared by every instruction flagged ex_valid - FRONTEND
    input exception_t fetch_ex_i,
    // An instruction flagged with an exception is queued - FRONTEND
    output logic ex_pending_o,

    // Pop
    // Handshake's valid with ID_STAGE - ID_STAGE
    output logic [CVA6Cfg.NrIssuePorts-1:0] valid_o,
    // Handshake's ready with ID_STAGE - ID_STAGE
    input logic [CVA6Cfg.NrIssuePorts-1:0] ready_i,
    // Handshake's data with ID_STAGE - ID_STAGE
    output fetch_entry_t [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_o
);

  localparam int unsigned DEPTH = CVA6Cfg.INSTR_QUEUE_FIFO_DEPTH;
  localparam int unsigned NR_PUSH_PORTS = CVA6Cfg.NrInstrQueuePushPort;
  localparam int unsigned NR_ISSUE_PORTS = CVA6Cfg.NrIssuePorts;
  // One bank per push port, each with a single write port
  localparam int unsigned NR_BANKS = NR_PUSH_PORTS;
  localparam int unsigned BANK_DEPTH = DEPTH / NR_BANKS;
  localparam int unsigned PTR_WIDTH = $clog2(DEPTH);
  localparam int unsigned COUNT_WIDTH = PTR_WIDTH + 1;
  localparam int unsigned POP_COUNT_WIDTH = $clog2(NR_ISSUE_PORTS + 1);
  localparam int unsigned BANK_INDEX_WIDTH = NR_BANKS > 1 ? $clog2(NR_BANKS) : 1;
  // Targets of the predicted taken instructions in the queue, oldest first:
  // the instruction after one of them is at its target, not next in memory.
  // A push waits while this FIFO is full.
  localparam int unsigned TARGET_DEPTH = CVA6Cfg.InstrQueueTargetEntries;
  localparam int unsigned TARGET_PTR_WIDTH = TARGET_DEPTH > 1 ? $clog2(TARGET_DEPTH) : 1;

  typedef struct packed {
    logic [CVA6Cfg.MAX_INSTR_WIDTH-1:0]     instruction;
    logic [CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] fragsize_m1;
    logic                                   predicted;
    cf_t                                    control_flow_type;
    logic                                   ras_checkpoint_valid;
    logic [CVA6Cfg.RAS_CKPT_ID_BITS-1:0]    ras_checkpoint_id;
    logic                                   ex_valid;
  } entry_t;

  // Slot s is in bank s % NR_BANKS, row s / NR_BANKS
  entry_t [NR_BANKS-1:0][BANK_DEPTH-1:0] mem_q;
  logic [DEPTH-1:0] valid_q;
  // Next slot to write, oldest slot
  logic [PTR_WIDTH-1:0] write_ptr_q, read_ptr_q;
  // Occupancy, redundant with valid_q, so that push_ready_o comes from a
  // register compare, not from a count of the valid slots
  logic [PTR_WIDTH:0] count_q;
  // Target FIFO: the predicted targets of the queued instructions, in order
  logic [TARGET_DEPTH-1:0][CVA6Cfg.VLEN-1:0] target_addr_q;
  logic [TARGET_PTR_WIDTH-1:0] target_write_ptr_q, target_read_ptr_q;
  logic [TARGET_PTR_WIDTH:0] target_count_q;
  // Address of the oldest instruction; loaded from push_addr_i when the
  // queue is empty
  logic [  CVA6Cfg.VLEN-1:0] head_addr_q;

  // Next slot of the target FIFO
  function automatic logic [TARGET_PTR_WIDTH-1:0] next_target_ptr(logic [TARGET_PTR_WIDTH-1:0] ptr);
    return TARGET_PTR_WIDTH'((TARGET_DEPTH == 1) ? 0 : (ptr + 1) % TARGET_DEPTH);
  endfunction

  logic [$clog2(NR_PUSH_PORTS+1)-1:0] push_count;
  logic [POP_COUNT_WIDTH-1:0] pop_count;
  logic target_push;
  logic [CVA6Cfg.VLEN-1:0] target_push_addr;
  logic [$clog2(NR_ISSUE_PORTS+1)-1:0] target_pop_count;

  // Push side: a free slot for each port, the ready ports a prefix. A
  // predicted taken instruction also needs a free target: only it waits.
  // Both from registers only.
  assign push_target_full_o = (32'(target_count_q) == TARGET_DEPTH);
  always_comb begin
    for (int i = 0; i < NR_PUSH_PORTS; i++) begin
      push_ready_o[i] = (i < (DEPTH - 32'(count_q)));
    end
    push_count = '0;
    target_push = 1'b0;
    target_push_addr = '0;
    for (int i = 0; i < NR_PUSH_PORTS; i++) begin
      push_count += push_i[i];
      if (push_i[i] && branch_predict_i[i].valid) begin
        target_push = 1'b1;
        target_push_addr = branch_predict_i[i].predict_address;
      end
    end
  end

  // Read: issue port i presents slot read_ptr_q + i
  entry_t [NR_ISSUE_PORTS-1:0] read_entry;
  logic [NR_ISSUE_PORTS-1:0] read_valid;
  // Address of the instruction on each issue port, and the slot of the
  // target FIFO it reads if predicted taken; entry NR_ISSUE_PORTS follows the
  // last port
  logic [NR_ISSUE_PORTS:0][CVA6Cfg.VLEN-1:0] entry_addr;
  logic [NR_ISSUE_PORTS:0][TARGET_PTR_WIDTH-1:0] target_read_ptr;
  for (genvar i = 0; i < NR_ISSUE_PORTS; i++) begin : gen_read
    logic [PTR_WIDTH-1:0] slot;
    assign slot = PTR_WIDTH'(read_ptr_q + i);
    assign read_entry[i] = mem_q[32'(slot)%NR_BANKS][32'(slot)/NR_BANKS];
    assign read_valid[i] = valid_q[slot];
  end

  // The chain runs on addr and target_ptr, entry_addr and target_read_ptr only
  // record it: an array read and written in the same process is seen as a
  // loop by some tools
  always_comb begin
    automatic logic [CVA6Cfg.VLEN-1:0] addr;
    automatic logic [TARGET_PTR_WIDTH-1:0] target_ptr;
    addr = head_addr_q;
    target_ptr = target_read_ptr_q;
    fetch_entry_o = '0;
    valid_o = '0;
    entry_addr[0] = addr;
    target_read_ptr[0] = target_ptr;
    for (int i = 0; i < NR_ISSUE_PORTS; i++) begin
      if (read_valid[i]) begin
        valid_o[i] = 1'b1;
        fetch_entry_o[i].address = addr;
        fetch_entry_o[i].instruction = read_entry[i].instruction;
        fetch_entry_o[i].fragsize_m1 = read_entry[i].fragsize_m1;
        fetch_entry_o[i].branch_predict.valid = read_entry[i].predicted;
        fetch_entry_o[i].branch_predict.cf = read_entry[i].control_flow_type;
        fetch_entry_o[i].branch_predict.predict_address = target_addr_q[target_ptr];
        fetch_entry_o[i].branch_predict.ras_checkpoint_valid = read_entry[i].ras_checkpoint_valid;
        fetch_entry_o[i].branch_predict.ras_checkpoint_id = read_entry[i].ras_checkpoint_id;
        if (read_entry[i].ex_valid) fetch_entry_o[i].ex = fetch_ex_i;
        if (read_entry[i].predicted) begin
          addr = target_addr_q[target_ptr];
          target_ptr = next_target_ptr(target_ptr);
        end else begin
          addr = addr +
              CVA6Cfg.VLEN'(ariane_pkg::instr_bytes(CVA6Cfg, 32'(read_entry[i].fragsize_m1)));
        end
      end
      entry_addr[i+1] = addr;
      target_read_ptr[i+1] = target_ptr;
    end
  end

  // Pop: a prefix of the issue ports
  always_comb begin
    pop_count = '0;
    target_pop_count = '0;
    for (int i = 0; i < NR_ISSUE_PORTS; i++) begin
      if (valid_o[i] && ready_i[i]) begin
        pop_count = POP_COUNT_WIDTH'(i + 1);
      end
    end
    for (int i = 0; i < NR_ISSUE_PORTS; i++) begin
      if (i < pop_count && read_entry[i].predicted) target_pop_count += 1;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      head_addr_q <= '0;
    end else if (count_q == 0 && push_i[0]) begin
      head_addr_q <= push_addr_i;
    end else if (pop_count != 0) begin
      head_addr_q <= entry_addr[pop_count];
    end
  end

  // Banks: port i writes slot write_ptr_q + i, in bank (write_ptr_q + i) % NR_BANKS. Each
  // bank selects its port from write_ptr_q, so that it has a single write port.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      valid_q  <= '0;
      write_ptr_q <= '0;
      read_ptr_q <= '0;
      count_q  <= '0;
      mem_q    <= '0;
      target_addr_q    <= '0;
      target_write_ptr_q    <= '0;
      target_read_ptr_q    <= '0;
      target_count_q <= '0;
    end else if (flush_i) begin
      valid_q  <= '0;
      write_ptr_q <= '0;
      read_ptr_q <= '0;
      count_q  <= '0;
      target_write_ptr_q    <= '0;
      target_read_ptr_q    <= '0;
      target_count_q <= '0;
    end else begin
      for (int i = 0; i < NR_ISSUE_PORTS; i++) begin
        if (i < pop_count) valid_q[PTR_WIDTH'(read_ptr_q+i)] <= 1'b0;
      end
      for (int bank = 0; bank < NR_BANKS; bank++) begin
        automatic logic [BANK_INDEX_WIDTH-1:0] port;
        automatic logic [PTR_WIDTH-1:0] slot;
        port = (NR_BANKS == 1) ? '0 : BANK_INDEX_WIDTH'(bank - write_ptr_q[BANK_INDEX_WIDTH-1:0]);
        slot = PTR_WIDTH'(write_ptr_q + port);
        if (push_i[port]) begin
          valid_q[slot] <= 1'b1;
          mem_q[bank][32'(slot)/NR_BANKS] <= '{
              instruction: instr_i[port],
              fragsize_m1: fragsize_m1_i[port],
              predicted: branch_predict_i[port].valid,
              control_flow_type: branch_predict_i[port].cf,
              ras_checkpoint_valid: branch_predict_i[port].ras_checkpoint_valid,
              ras_checkpoint_id: branch_predict_i[port].ras_checkpoint_id,
              ex_valid: ex_valid_i[port]
          };
        end
      end
      write_ptr_q <= PTR_WIDTH'(write_ptr_q + push_count);
      read_ptr_q <= PTR_WIDTH'(read_ptr_q + pop_count);
      count_q <= count_q + COUNT_WIDTH'(push_count) - COUNT_WIDTH'(pop_count);
      if (target_push) begin
        target_addr_q[target_write_ptr_q] <= target_push_addr;
        target_write_ptr_q <= next_target_ptr(target_write_ptr_q);
      end
      target_read_ptr_q <= target_read_ptr[pop_count];
      target_count_q <= target_count_q + target_push - target_pop_count;
    end
  end

  always_comb begin
    ex_pending_o = 1'b0;
    for (int bank = 0; bank < NR_BANKS; bank++) begin
      for (int row = 0; row < BANK_DEPTH; row++) begin
        ex_pending_o |= valid_q[row*NR_BANKS+bank] & mem_q[bank][row].ex_valid;
      end
    end
  end

  // pragma translate_off
  initial begin
    assert (DEPTH % NR_BANKS == 0 && DEPTH == 2 ** PTR_WIDTH)
    else $fatal(1, "[instr_queue] the depth must be a power of 2 and a multiple of the push ports");
  end
  // The exception of a valid fetch entry has no unknown bit
  for (genvar i = 0; i < NR_ISSUE_PORTS; i++) begin : gen_fetch_entry_known
    fetch_entry_known :
    assert property (@(posedge clk_i) disable iff (!rst_ni) valid_o[i] |-> !$isunknown(
        fetch_entry_o[i].ex
    ))
    else $error("[instr_queue] fetch entry exception has unknown bits");
  end
  // The occupancy counter matches the valid slots
  count_matches :
  assert property (@(posedge clk_i) disable iff (!rst_ni) 32'(count_q) == $countones(valid_q))
  else $error("[instr_queue] occupancy counter differs from the valid slots");
  push_prefix :
  assert property (@(posedge clk_i) disable iff (!rst_ni) ((push_i + 1'b1) & push_i) == '0)
  else $error("[instr_queue] the pushed ports are not a prefix");
  logic [NR_PUSH_PORTS-1:0] push_predicted;
  for (genvar i = 0; i < NR_PUSH_PORTS; i++) begin : gen_push_predicted
    assign push_predicted[i] = branch_predict_i[i].valid;
  end
  one_target_per_push :
  assert property (@(posedge clk_i) disable iff (!rst_ni) $countones(push_i & push_predicted) <= 1)
  else $error("[instr_queue] more than one predicted instruction pushed");
  target_room :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      target_push && !flush_i |-> !push_target_full_o)
  else $error("[instr_queue] predicted target pushed with no free entry");
  // pragma translate_on

endmodule
