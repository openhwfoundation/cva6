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
// Description: Instruction realigner
//
// Splits the fetch blocks into instructions. The blocks are written into a
// buffer of INSTR_REALIGN_SLOTS block slots, a block into the slot given by
// its address bits just above the fetch block alignment (the slots of the
// row store of frontend_bp_tables). Each slot holds the block, a valid bit,
// its fetch fault flag and the size of an instruction starting at each of
// its fragments of MIN_INSTR_WIDTH bits (16 bits with C, 32 bits without),
// decoded at push.
//
// The buffer is also a ring of fragments indexed by the address bits of a
// fragment, modulo its size. From the address of the next instruction
// (head_addr_q), the realigner chains the sizes and presents up to
// NrInstrRealignPort instructions per cycle, at any alignment and across
// block boundaries. An instruction is complete when its fragments lie in
// valid slots, within INSTR_REALIGN_BLOCKS blocks of the head block.
//
// The valid slots hold consecutive fetch blocks from the head block: a
// block is accepted only while fewer than INSTR_REALIGN_BLOCKS blocks
// remain, and every break of sequence empties the buffer. The realigner
// does not decide which instructions leave:
//   - pop_i: the ports taken in this cycle (always a prefix). The slots of
//     the blocks entirely taken are freed.
//   - flush_after_pop_i: empties the buffer after the taken ports, used
//     after a predicted taken branch. With prediction_pending_i the block
//     pushed in the same cycle (the predicted target) is kept.
//
// A block that carries a fetch fault ends the instruction that reaches it:
// that instruction is presented with ex_valid_o even if it is incomplete.
//
// Ports, by group: clock, reset and flush; push of fetch blocks (fetch
// interface); pop controls (dispatch); realigned instructions.

module instr_realign
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Empty the realigner - FRONTEND
    input logic flush_i,

    // Push
    // Fetch block is pushed - FETCH_IF
    input logic push_i,
    // Fetch block address - FETCH_IF
    input logic [CVA6Cfg.VLEN-1:0] push_addr_i,
    // Fetch block - FETCH_IF
    input logic [CVA6Cfg.FETCH_WIDTH-1:0] push_data_i,
    // Fetch block raised an exception - FETCH_IF
    input logic push_ex_valid_i,
    // Room for a fetch block once the popped instructions are gone - FRONTEND
    output logic push_ready_o,

    // Pop
    // Instructions taken this cycle, a prefix of the ports - DISPATCH
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] pop_i,
    // Empty the realigner once the popped instructions are taken - DISPATCH
    input logic flush_after_pop_i,
    // With flush_after_pop_i, keep the block pushed this cycle - DISPATCH
    input logic prediction_pending_i,

    // Realigned instructions
    // Instruction is complete - DISPATCH, BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] valid_o,
    // Instruction comes from a block which raised an exception - DISPATCH
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] ex_valid_o,
    // Instruction address, entry N is the address following the last one - DISPATCH, BP
    output logic [CVA6Cfg.NrInstrRealignPort:0][CVA6Cfg.VLEN-1:0] addr_o,
    // Instruction size, in fragments minus one - INSTR_QUEUE, SCAN
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] fragsize_m1_o,
    // Instruction - DISPATCH, BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.MAX_INSTR_WIDTH-1:0] instr_o,
    // A fetch block flagged with an exception is held - FRONTEND
    output logic ex_pending_o
);

  localparam int unsigned FRAGMENT_WIDTH = CVA6Cfg.MIN_INSTR_WIDTH;
  localparam int unsigned FRAGMENT_OFFSET_BITS = $clog2(FRAGMENT_WIDTH / 8);
  localparam int unsigned MAX_INSTR_FRAGMENTS = CVA6Cfg.MAX_INSTR_WIDTH / FRAGMENT_WIDTH;
  localparam int unsigned MAX_INSTR_FRAGMENTS_LOG2 = $clog2(MAX_INSTR_FRAGMENTS);
  localparam int unsigned BLOCK_FRAGMENTS = CVA6Cfg.FETCH_WIDTH / FRAGMENT_WIDTH;
  localparam int unsigned BLOCK_FRAGMENT_BITS = CVA6Cfg.FETCH_ALIGN_BITS - FRAGMENT_OFFSET_BITS;
  localparam int unsigned NR_SLOTS = CVA6Cfg.INSTR_REALIGN_SLOTS;
  localparam int unsigned SLOT_BITS = $clog2(NR_SLOTS);
  localparam int unsigned MAX_BLOCKS = CVA6Cfg.INSTR_REALIGN_BLOCKS;
  // The slots seen as fragments, indexed by the fragment address bits
  localparam int unsigned BUFFER_FRAGMENTS = NR_SLOTS * BLOCK_FRAGMENTS;
  localparam int unsigned INDEX_BITS = SLOT_BITS + BLOCK_FRAGMENT_BITS;
  // Fragments of the blocks held, from the first fragment of the head block
  localparam int unsigned HELD_FRAGMENTS = MAX_BLOCKS * BLOCK_FRAGMENTS;
  // Offset from the first fragment of the head block: worst case of an
  // unaligned head and every port holding an instruction of maximum size
  localparam int unsigned OFFSET_RANGE = MAX_INSTR_FRAGMENTS * CVA6Cfg.NrInstrRealignPort + BLOCK_FRAGMENTS;
  localparam int unsigned OFFSET_BITS = $clog2(OFFSET_RANGE);
  // Size of an instruction in bytes
  localparam int unsigned SIZE_BYTES_BITS = $clog2(CVA6Cfg.MAX_INSTR_WIDTH / 8 + 1);
  // Width of the consistency check: the block address or distance (32 bits)
  localparam int unsigned CHECK_ADDR_BITS = (CVA6Cfg.VLEN - CVA6Cfg.FETCH_ALIGN_BITS > 32) ?
      CVA6Cfg.VLEN - CVA6Cfg.FETCH_ALIGN_BITS : 32;

  // ------------------------------------------------------------
  // Slots
  // ------------------------------------------------------------
  logic [NR_SLOTS-1:0][BLOCK_FRAGMENTS-1:0][FRAGMENT_WIDTH-1:0] slot_data_q;
  logic [NR_SLOTS-1:0][BLOCK_FRAGMENTS-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] slot_fragsize_m1_q;
  logic [NR_SLOTS-1:0] slot_ex_valid_q, slot_valid_q, slot_valid_d;
  // Slots freed by the instructions popped this cycle, valid slots left
  logic [NR_SLOTS-1:0] slot_popped, slot_kept;

  // The same, one entry per fragment of the buffer
  logic [BUFFER_FRAGMENTS-1:0][FRAGMENT_WIDTH-1:0] buffer_data;
  logic [BUFFER_FRAGMENTS-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] buffer_fragsize_m1;
  logic [BUFFER_FRAGMENTS-1:0] buffer_ex_valid, buffer_valid;
  assign buffer_data = slot_data_q;
  assign buffer_fragsize_m1 = slot_fragsize_m1_q;
  for (genvar f = 0; f < BUFFER_FRAGMENTS; f++) begin : gen_buffer_fragment
    assign buffer_ex_valid[f] = slot_ex_valid_q[f/BLOCK_FRAGMENTS];
    assign buffer_valid[f] = slot_valid_q[f/BLOCK_FRAGMENTS];
  end

  // Size decoded at each fragment of the block pushed
  logic [BLOCK_FRAGMENTS-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] push_fragsize_m1;
  for (genvar k = 0; k < BLOCK_FRAGMENTS; k++) begin : gen_predecode
    assign push_fragsize_m1[k] = CVA6Cfg.INSTR_FRAGSIZE_BITS'(ariane_pkg::instr_fragsize_m1(
        CVA6Cfg, 16'(push_data_i[k*FRAGMENT_WIDTH+:FRAGMENT_WIDTH])
    ));
  end

  logic [SLOT_BITS-1:0] push_slot;
  logic push_accepted;
  assign push_slot = push_addr_i[CVA6Cfg.FETCH_ALIGN_BITS+:SLOT_BITS];
  // A flush drops the block pushed, a flush after the pop too unless it is
  // the predicted target
  assign push_accepted = push_i && !flush_i && (!flush_after_pop_i || prediction_pending_i);

  // ------------------------------------------------------------
  // Extraction
  // ------------------------------------------------------------
  // Address of the next instruction, its slot and its buffer index
  logic [CVA6Cfg.VLEN-1:0] head_addr_q, head_addr_d;
  logic [ SLOT_BITS-1:0] head_slot;
  logic [INDEX_BITS-1:0] head_block_index;
  assign head_slot = head_addr_q[CVA6Cfg.FETCH_ALIGN_BITS+:SLOT_BITS];
  assign head_block_index = INDEX_BITS'(head_slot) << BLOCK_FRAGMENT_BITS;

  // Size in fragments and in bytes of the instruction on each port, and
  // offset of its first fragment from the first fragment of the head block;
  // entry NrInstrRealignPort is the fragment following the last port
  logic [CVA6Cfg.NrInstrRealignPort-1:0][MAX_INSTR_FRAGMENTS_LOG2:0] instr_fragments;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][SIZE_BYTES_BITS-1:0] instr_size_bytes;
  logic [CVA6Cfg.NrInstrRealignPort:0][OFFSET_BITS-1:0] fragment_offset;

  // present: every fragment of the instruction is valid so far; faulted: a
  // fragment flagged with a fetch exception ends it
  logic present, faulted;
  always_comb begin
    logic [INDEX_BITS-1:0] index;
    valid_o = '0;
    instr_o = '0;
    ex_valid_o = '0;
    fragsize_m1_o = '0;
    instr_fragments = '0;
    instr_size_bytes = '0;
    addr_o = '0;
    fragment_offset = '0;

    fragment_offset[0] = OFFSET_BITS'(head_addr_q[CVA6Cfg.FETCH_ALIGN_BITS-1:0] >> FRAGMENT_OFFSET_BITS);
    addr_o[0] = head_addr_q;

    for (int unsigned i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
      index = INDEX_BITS'(head_block_index + fragment_offset[i]);
      fragsize_m1_o[i] = buffer_fragsize_m1[index];
      instr_fragments[i] = fragsize_m1_o[i] + 1;
      instr_size_bytes[i] = SIZE_BYTES_BITS'(instr_fragments[i]) << FRAGMENT_OFFSET_BITS;
      addr_o[i+1] = addr_o[i] + CVA6Cfg.VLEN'(instr_size_bytes[i]);
      fragment_offset[i+1] = OFFSET_BITS'(instr_fragments[i]) + fragment_offset[i];
      // The instruction must lie in the blocks held, and all its fragments
      // be valid. A fragment flagged with a fetch exception ends it early:
      // the fetch stops after a fault, the fragments after it never come,
      // and the instruction is presented to raise the exception.
      present = 1'b1;
      faulted = 1'b0;
      if ((32'(instr_fragments[i]) + 32'(fragment_offset[i])) <= HELD_FRAGMENTS) begin
        for (int unsigned k = 0; k < MAX_INSTR_FRAGMENTS; k++) begin
          index = INDEX_BITS'(32'(head_block_index) + 32'(fragment_offset[i]) + k);
          if (k < instr_fragments[i] && !faulted) begin
            present &= buffer_valid[index];
            instr_o[i][k*FRAGMENT_WIDTH+:FRAGMENT_WIDTH] = buffer_data[index];
            if (buffer_valid[index] && buffer_ex_valid[index]) begin
              ex_valid_o[i] = 1'b1;
              faulted = present;
            end
          end
        end
        valid_o[i] = present || faulted;
      end
    end
  end

  // Where the next instruction is, and the slots of the blocks the popped
  // prefix leaves
  logic [OFFSET_BITS-1:0] pop_blocks;
  always_comb begin
    head_addr_d = head_addr_q;
    pop_blocks  = '0;
    for (int i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
      if (pop_i[i]) begin
        head_addr_d = addr_o[i+1];
        pop_blocks  = fragment_offset[i+1] >> BLOCK_FRAGMENT_BITS;
      end
    end
    for (int unsigned s = 0; s < NR_SLOTS; s++) begin
      slot_popped[s] = 32'(SLOT_BITS'(SLOT_BITS'(s) - head_slot)) < 32'(pop_blocks);
    end
  end

  assign slot_kept = slot_valid_q & ~slot_popped;
  // At most MAX_BLOCKS blocks held: the slot of the next block is then free
  logic [SLOT_BITS:0] block_count;
  always_comb begin
    block_count = '0;
    for (int unsigned s = 0; s < NR_SLOTS; s++) begin
      block_count += (SLOT_BITS + 1)'(slot_valid_q[s]);
    end
  end
  assign push_ready_o = 32'(block_count) < MAX_BLOCKS || |pop_blocks;
  // The blocks dropped in this cycle do not count
  assign ex_pending_o = |(slot_valid_q & slot_ex_valid_q) && !flush_after_pop_i;

  always_comb begin
    slot_valid_d = (flush_i || flush_after_pop_i) ? '0 : slot_kept;
    if (push_accepted) slot_valid_d[push_slot] = 1'b1;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      head_addr_q <= '0;
      slot_valid_q <= '0;
      slot_data_q <= '0;
      slot_ex_valid_q <= '0;
      slot_fragsize_m1_q <= '0;
    end else begin
      if (block_count == 0 || (push_i && flush_after_pop_i && prediction_pending_i)) begin
        head_addr_q <= push_addr_i;
      end else if (|pop_i) begin
        head_addr_q <= head_addr_d;
      end
      slot_valid_q <= slot_valid_d;
      if (push_accepted) begin
        slot_data_q[push_slot] <= push_data_i;
        slot_fragsize_m1_q[push_slot] <= push_fragsize_m1;
        slot_ex_valid_q[push_slot] <= push_ex_valid_i;
      end
    end
  end

  // pragma translate_off
  pop_is_prefix :
  assert property (@(posedge clk_i) disable iff (!rst_ni) ((pop_i + 1) & pop_i) == '0)
  else $error("[instr_realign] popped ports are not a prefix");

  pop_is_valid :
  assert property (@(posedge clk_i) disable iff (!rst_ni) (pop_i & ~valid_o) == '0)
  else $error("[instr_realign] an incomplete instruction is popped");

  push_into_free_slot :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      push_accepted && !flush_after_pop_i |-> !slot_kept[push_slot])
  else $error("[instr_realign] a block is pushed into a slot in use");

  blocks_held_bounded :
  assert property (@(posedge clk_i) disable iff (!rst_ni) 32'(block_count) <= MAX_BLOCKS)
  else $error("[instr_realign] more than INSTR_REALIGN_BLOCKS blocks are held");

  // The valid slots hold consecutive fetch blocks from the head block: every
  // break of sequence empties the realigner, and a block refused is fetched
  // again. The row store of frontend_bp_tables finds the row of a block from
  // its address on this ground. The block address of each slot is kept for
  // this check only.
  logic [NR_SLOTS-1:0][CVA6Cfg.VLEN-CVA6Cfg.FETCH_ALIGN_BITS-1:0] check_block_addr_q;
  logic check_blocks_consecutive;

  always_ff @(posedge clk_i) begin
    if (push_accepted) begin
      check_block_addr_q[push_slot] <= push_addr_i[CVA6Cfg.VLEN-1:CVA6Cfg.FETCH_ALIGN_BITS];
    end
  end

  always_comb begin
    int unsigned distance;
    check_blocks_consecutive = 1'b1;
    for (int unsigned s = 0; s < NR_SLOTS; s++) begin
      distance = 32'(SLOT_BITS'(SLOT_BITS'(s) - head_slot));
      if (slot_valid_q[s]) begin
        check_blocks_consecutive &= distance < 32'(block_count) &&
            CHECK_ADDR_BITS'(check_block_addr_q[s]) ==
            CHECK_ADDR_BITS'(head_addr_q[CVA6Cfg.VLEN-1:CVA6Cfg.FETCH_ALIGN_BITS]) +
            CHECK_ADDR_BITS'(distance);
      end
    end
  end

  blocks_are_consecutive :
  assert property (@(posedge clk_i) disable iff (!rst_ni) check_blocks_consecutive)
  else $error("[instr_realign] the valid slots do not hold consecutive blocks from the head block");
  // pragma translate_on

endmodule
