//Copyright (C) 2018 to present,
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 2.0 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-2.0. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Contributors:
//   Florian Zaruba, ETH Zurich - Original Author
//   Luis Vitorio Cargnini, IEEE
//   Yannick Casamatta, Thales

// Description: Return address stack, with its checkpoints
//
// Stack: a linked list in DEPTH entries {addr, prev}, prev being the index
// of the entry below. Its state is {top, slots}, slots holding one bit per
// entry of the stack (empty when zero). A push writes {address, prev = top}
// into an entry n and top takes n. A pop clears the bit of the top entry and
// top takes its prev; when that prev is off the stack, the stack becomes
// empty, so top never names an entry off the stack. A pop and a push in the
// same cycle replace the top entry. flush_bp_i empties the stack.
//
// Checkpoints: the stack is updated when a call or return is pushed into the
// instruction queue, before it is resolved. Each push or pop takes a
// checkpoint that saves only {top, slots}, and the instruction carries its
// id. A misprediction restores the checkpoint (or the base state before the
// oldest live one) and frees the younger ones; a correct resolution frees
// the older ones. With no free checkpoint, a call or return waits in the
// realigner. A restore drops the push and pop of its cycle (the
// misprediction flushes the realigner), so the entry a push writes is chosen
// from registers only.
//
// Entry of a push: the entries of a restorable state (live checkpoint or
// base) are pinned, so a restored stack still holds its addresses. A push
// takes top + 1 when that entry is neither on the stack nor pinned (a stack
// without misprediction is then laid out in place), else the first such
// entry; when there is none, an entry pinned only, so that a restorable state
// loses an entry, never the stack in use; when the stack is full, top + 1,
// which overwrites the oldest address. pinned is a register: a state that
// becomes restorable in a cycle is the current one, whose entries are on the
// stack. With checkpoints, a pop and a push write a new entry and leave the
// popped one to the states that can restore it; without, they rewrite the
// top entry in place. See the "Frontend" chapter of the design manual (ras).

module ras #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type bp_resolve_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,

    // Flushes
    // Empty the stack and drop every checkpoint - CONTROLLER
    input logic flush_bp_i,
    // Every instruction in flight in the frontend is dropped: no push or pop,
    // and the checkpoints are dropped unless a misprediction restores one
    // - FRONTEND
    input logic flush_frontend_i,

    // Stack
    // Push push_addr_i - FRONTEND
    input logic push_i,
    // Pop the top entry; with push_i, replace it - FRONTEND
    input logic pop_i,
    input logic [CVA6Cfg.VLEN-1:0] push_addr_i,
    // Top entry of the stack, valid when the stack is not empty - FRONTEND
    output logic top_valid_o,
    output logic [CVA6Cfg.VLEN-1:0] top_addr_o,

    // Checkpoints
    // The instruction of the port is pushed into the queue and pushes or
    // pops the stack - FRONTEND
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] dispatch_ras_operation_i,
    // No checkpoint is free: an instruction that pushes or pops waits
    // - FRONTEND
    output logic checkpoint_full_o,
    // Checkpoint the instruction of each port restores - FRONTEND
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] checkpoint_valid_o,
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.RAS_CKPT_ID_BITS-1:0] checkpoint_id_o,

    // Repair
    // Resolved control flow instruction: a misprediction restores its
    // checkpoint - EXECUTE
    input bp_resolve_t resolved_branch_i
);

  localparam int unsigned DEPTH = CVA6Cfg.RASDepth > 0 ? CVA6Cfg.RASDepth : 1;
  localparam int unsigned INDEX_BITS = DEPTH > 1 ? $clog2(DEPTH) : 1;

  // Entry of the stack: a return address and the index of the entry below
  typedef struct packed {
    logic [CVA6Cfg.VLEN-1:0] addr;
    logic [INDEX_BITS-1:0]   prev;
  } entry_t;

  // State of the stack, saved by a checkpoint: top entry and entries of the
  // stack
  typedef struct packed {
    logic [INDEX_BITS-1:0] top;
    logic [DEPTH-1:0]      slots;
  } pointers_t;

  entry_t [DEPTH-1:0] stack_q;
  // ptr_q: the pointers; ptr_base: the pointers after the restore of this
  // cycle
  pointers_t ptr_d, ptr_q, ptr_base;
  // Replace the pointers with restore_ptr, dropping the push and pop of this
  // cycle
  logic restore;
  pointers_t restore_ptr;
  // Entry written this cycle (one-hot)
  logic [DEPTH-1:0] write;
  entry_t write_entry;
  // Entries of the states a checkpoint (or the base) could restore last cycle
  logic [DEPTH-1:0] pinned_d, pinned_q;
  // Prev of the top entry
  logic [INDEX_BITS-1:0] top_prev;
  // One-hot: top entry, top + 1
  logic [DEPTH-1:0] top_onehot, next_onehot;
  // Entry a push takes alone (push_*) or with a pop (replace_*)
  logic [DEPTH-1:0] push_onehot, replace_onehot;
  logic [INDEX_BITS-1:0] push_index, replace_index;
  // Stack after a pop and a push without the new entry, after a pop
  logic [DEPTH-1:0] replace_slots, pop_slots;

  // One-hot entry to write, among the entries not busy, else (every entry
  // busy) the entries not on the stack, else (full stack) all of them: pref
  // when it is one of them, else the first one
  function automatic logic [DEPTH-1:0] pick_entry(
      input logic [DEPTH-1:0] stack, input logic [DEPTH-1:0] busy, input logic [DEPTH-1:0] pref);
    logic [DEPTH-1:0] candidates;
    if (busy != '1) candidates = ~busy;
    else if (stack != '1) candidates = ~stack;
    else candidates = '1;
    if ((pref & candidates) != '0) pick_entry = pref;
    else pick_entry = candidates & ~(candidates - DEPTH'(1));
  endfunction

  function automatic logic [INDEX_BITS-1:0] onehot_index(input logic [DEPTH-1:0] onehot);
    onehot_index = '0;
    for (int unsigned i = 0; i < DEPTH; i++) begin
      if (onehot[i]) onehot_index |= INDEX_BITS'(i);
    end
  endfunction

  // --------------------
  // Stack
  // --------------------
  // The top entry is valid while the stack holds an entry pushed since the
  // last flush and not popped
  assign top_addr_o  = stack_q[ptr_q.top].addr;
  assign top_valid_o = (ptr_q.slots != '0);

  // top_onehot and next_onehot (top + 1, i.e. top_onehot rotated left)
  assign top_onehot  = DEPTH'(1) << ptr_q.top;
  if (DEPTH > 1) begin : gen_next_rotate
    assign next_onehot = {top_onehot[DEPTH-2:0], top_onehot[DEPTH-1]};
  end else begin : gen_next_single
    assign next_onehot = top_onehot;
  end

  // The candidates come from registers only: push_i and pop_i select one
  always_comb begin
    top_prev = stack_q[ptr_q.top].prev;
    replace_slots = ptr_q.slots & ~top_onehot;
    // The bottom entry links to an entry off the stack: a pop empties it
    pop_slots = replace_slots[top_prev] ? replace_slots : '0;
    push_onehot = pick_entry(ptr_q.slots, ptr_q.slots | pinned_q, next_onehot);
    push_index = onehot_index(push_onehot);
    // With checkpoints, the state of the stack can be restored (it is the one
    // of the last checkpoint or the base one): a pop and a push keep its top
    // entry and write the entry of a push. Without, they rewrite the top.
    if (CVA6Cfg.RASCkptEntries != 0) begin
      replace_onehot = push_onehot;
      replace_index  = push_index;
    end else begin
      replace_onehot = top_onehot;
      replace_index  = ptr_q.top;
    end
  end

  // The state after each operation, from registers only
  pointers_t push_ptr, replace_ptr, pop_ptr;
  assign push_ptr = '{top: push_index, slots: ptr_q.slots | push_onehot};
  assign replace_ptr = '{top: replace_index, slots: replace_slots | replace_onehot};
  assign pop_ptr = '{top: top_prev, slots: pop_slots};

  always_comb begin
    ptr_base = restore ? restore_ptr : ptr_q;
    write = '0;
    if (push_i && !restore) write = pop_i ? replace_onehot : push_onehot;
    write_entry.addr = push_addr_i;
    // A pop and a push together replace the top entry: the new one links to
    // the entry below it
    write_entry.prev = pop_i ? top_prev : ptr_q.top;

    // A restore drops the push and pop of its cycle
    unique case ({
      restore, push_i, pop_i
    })
      3'b010:  ptr_d = push_ptr;
      3'b011:  ptr_d = replace_ptr;
      3'b001:  ptr_d = pop_ptr;
      default: ptr_d = ptr_base;
    endcase

    if (flush_bp_i) begin
      ptr_d = '0;
      write = '0;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      ptr_q    <= '0;
      pinned_q <= '0;
      stack_q  <= '0;
    end else begin
      ptr_q    <= ptr_d;
      // The stack and the checkpoints are emptied by a flush
      pinned_q <= flush_bp_i ? '0 : pinned_d;
      for (int unsigned i = 0; i < DEPTH; i++) begin
        if (write[i]) stack_q[i] <= write_entry;
      end
    end
  end

  // --------------------
  // Checkpoints
  // --------------------
  localparam int unsigned NR_CHECKPOINTS = CVA6Cfg.RASCkptEntries;
  localparam int unsigned CHECKPOINT_ID_BITS = CVA6Cfg.RAS_CKPT_ID_BITS;
  localparam int unsigned CHECKPOINT_INDEX_BITS = NR_CHECKPOINTS > 1 ? $clog2(NR_CHECKPOINTS) : 1;

  if (NR_CHECKPOINTS == 0) begin : gen_no_checkpoints
    assign restore = 1'b0;
    assign restore_ptr = '0;
    assign pinned_d = '0;
    assign checkpoint_full_o = 1'b0;
    assign checkpoint_valid_o = '0;
    assign checkpoint_id_o = '0;
  end else begin : gen_checkpoints
    // Live checkpoints: from checkpoint_head_q (oldest) to checkpoint_tail_q
    // (next to take), the ids counting modulo 2 * NR_CHECKPOINTS so that a
    // full pool differs from an empty one. Entry id modulo NR_CHECKPOINTS:
    // the pointers after the push or pop of that checkpoint.
    pointers_t [NR_CHECKPOINTS-1:0] checkpoint_q;
    // Pointers before the oldest live checkpoint: restored by a resolution
    // that names no live checkpoint
    pointers_t base_ptr_q;
    logic [CHECKPOINT_ID_BITS-1:0] checkpoint_head_q, checkpoint_tail_q;
    // Last checkpoint taken, none since the last flush when invalid
    logic last_checkpoint_valid_q;
    logic [CHECKPOINT_ID_BITS-1:0] last_checkpoint_id_q;

    // resolved_valid: a resolution not dropped by the flush of this cycle;
    // take_checkpoint: a push or pop takes a checkpoint this cycle
    logic is_mispredict, resolved_valid, take_checkpoint;
    // Checkpoint id of the resolved instruction, number of live checkpoints
    logic [CHECKPOINT_ID_BITS-1:0] resolved_id, live_count;
    logic resolved_live;

    assign is_mispredict = resolved_branch_i.valid && resolved_branch_i.is_mispredict;
    assign resolved_id = resolved_branch_i.ras_checkpoint_id;
    assign live_count = CHECKPOINT_ID_BITS'(checkpoint_tail_q - checkpoint_head_q);
    // A resolution names a live checkpoint, else it was taken before the
    // last flush
    assign resolved_live = resolved_branch_i.ras_checkpoint_valid && (CHECKPOINT_ID_BITS'(resolved_id - checkpoint_head_q) < live_count);
    // A resolution with the flush of a trap or a fence comes from an
    // instruction the flush drops
    assign resolved_valid = resolved_branch_i.valid && (!flush_frontend_i || is_mispredict);
    assign take_checkpoint = push_i || pop_i;

    assign checkpoint_full_o = (live_count == CHECKPOINT_ID_BITS'(NR_CHECKPOINTS));

    // A state can be restored while its checkpoint is live, and the base
    // one. Registered: a state that becomes restorable in a cycle is the
    // state of the stack (a checkpoint or the base taken from ptr_d), whose
    // entries are on the stack and thus not written either.
    always_comb begin
      logic [CHECKPOINT_INDEX_BITS-1:0] distance;
      pinned_d = base_ptr_q.slots;
      for (int unsigned i = 0; i < NR_CHECKPOINTS; i++) begin
        // Position of entry i from the oldest live checkpoint
        distance = CHECKPOINT_INDEX_BITS'(i) - checkpoint_head_q[CHECKPOINT_INDEX_BITS-1:0];
        if (CHECKPOINT_ID_BITS'(distance) < live_count) begin
          pinned_d |= checkpoint_q[i].slots;
        end
      end
    end

    assign restore = is_mispredict;
    assign restore_ptr = resolved_live ? checkpoint_q[resolved_id[CHECKPOINT_INDEX_BITS-1:0]] : base_ptr_q;

    // An instruction restores the last checkpoint before it; a call or a
    // return takes its own, the stack after its push or pop being right
    // whatever its target. At most one checkpoint is taken per cycle: the
    // dispatch stops after an instruction that pushes or pops.
    always_comb begin
      for (int unsigned i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
        checkpoint_valid_o[i] = last_checkpoint_valid_q;
        checkpoint_id_o[i] = last_checkpoint_id_q;
        for (int unsigned j = 0; j <= i; j++) begin
          if (dispatch_ras_operation_i[j]) begin
            checkpoint_valid_o[i] = 1'b1;
            checkpoint_id_o[i] = checkpoint_tail_q;
          end
        end
      end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        checkpoint_q            <= '0;
        base_ptr_q              <= '0;
        checkpoint_head_q       <= '0;
        checkpoint_tail_q       <= '0;
        last_checkpoint_valid_q <= 1'b0;
        last_checkpoint_id_q    <= '0;
      end else begin
        if (flush_bp_i) begin
          // The stack is emptied: so is every checkpoint
          base_ptr_q              <= '0;
          checkpoint_head_q       <= checkpoint_tail_q;
          last_checkpoint_valid_q <= 1'b0;
        end else if (is_mispredict) begin
          // Back to the state before the instructions the flush drops
          if (resolved_live) begin
            if (resolved_id != checkpoint_head_q) begin
              base_ptr_q        <= checkpoint_q[CHECKPOINT_INDEX_BITS'(resolved_id-1)];
              checkpoint_head_q <= resolved_id;
            end
            checkpoint_tail_q <= CHECKPOINT_ID_BITS'(resolved_id + 1);
            last_checkpoint_id_q <= resolved_id;
          end else begin
            base_ptr_q              <= ptr_d;
            checkpoint_head_q       <= checkpoint_tail_q;
            last_checkpoint_valid_q <= 1'b0;
          end
        end else if (flush_frontend_i) begin
          // Every instruction in flight is dropped: no checkpoint is needed
          base_ptr_q              <= ptr_d;
          checkpoint_head_q       <= checkpoint_tail_q;
          last_checkpoint_valid_q <= 1'b0;
        end else begin
          // Resolved without misprediction: the checkpoints older than the
          // resolved one are freed
          if (resolved_valid && resolved_live && resolved_id != checkpoint_head_q) begin
            base_ptr_q        <= checkpoint_q[CHECKPOINT_INDEX_BITS'(resolved_id-1)];
            checkpoint_head_q <= resolved_id;
          end
          if (take_checkpoint) begin
            checkpoint_q[checkpoint_tail_q[CHECKPOINT_INDEX_BITS-1:0]] <= ptr_d;
            checkpoint_tail_q <= CHECKPOINT_ID_BITS'(checkpoint_tail_q + 1);
            last_checkpoint_valid_q <= 1'b1;
            last_checkpoint_id_q <= checkpoint_tail_q;
          end
        end
      end
    end

    // pragma translate_off
    initial begin
      // With a single checkpoint, the one of the last resolved instruction
      // is never freed: the next call or return would wait for a flush
      assert (NR_CHECKPOINTS >= 2 && NR_CHECKPOINTS == 2 ** CHECKPOINT_INDEX_BITS)
      else $fatal(1, "[ras] RASCkptEntries must be 0 or a power of 2 from 2");
    end
    no_checkpoint_when_full :
    assert property (@(posedge clk_i) disable iff (!rst_ni) take_checkpoint |-> !checkpoint_full_o)
    else $error("[ras] checkpoint taken with no free entry");
    resolved_checkpoint_live :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        (resolved_valid && !flush_frontend_i && resolved_branch_i.ras_checkpoint_valid && last_checkpoint_valid_q) |-> resolved_live)
    else $error("[ras] resolution of a checkpoint already freed");
    // pragma translate_on
  end

  // pragma translate_off
  // The entry written and the next pointers come from ptr_q
  no_push_pop_on_restore :
  assert property (@(posedge clk_i) disable iff (!rst_ni) restore |-> !push_i && !pop_i)
  else $error("[ras] push or pop in the cycle of a restore");
  // A push writes neither an entry of the stack nor an entry of a state a
  // checkpoint can restore, unless every entry is one of them (without
  // checkpoints, a pop and a push rewrite the top entry)
  no_write_of_busy_entry :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      (write & (ptr_q.slots | pinned_q) & ~((CVA6Cfg.RASCkptEntries == 0 && pop_i) ? top_onehot : '0)) != '0
      |-> (ptr_q.slots | pinned_q) == '1)
  else $error("[ras] entry of the stack or of a checkpoint overwritten");
  // A non-empty stack has its top entry on the stack
  top_on_chain :
  assert property (@(posedge clk_i) disable iff (!rst_ni) ptr_q.slots != '0 |-> ptr_q.slots[ptr_q.top])
  else $error("[ras] top entry off the stack");
  if (DEPTH != 2 ** INDEX_BITS) begin : gen_index_check
    // The pointers always name an entry of the stack
    pointers_in_range :
    assert property (@(posedge clk_i) disable iff (!rst_ni) 32'(ptr_q.top) < DEPTH)
    else $error("[ras] pointer out of the stack");
  end
  // pragma translate_on
endmodule
