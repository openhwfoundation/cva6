// Copyright 2026 Thales DIS France SAS
//
// SPDX-License-Identifier: SHL-0.51
//
// Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
// (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
// Unless required by applicable law or agreed to in writing, software, hardware and materials
// distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
// governing permissions and limitations under the License.
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Description: CV-X-IF commit interface of CVA6 (CV-X-IF v1.0.0, "Commit interface").
//
// An offloaded instruction is speculative: an older instruction may still trap or be flushed.
// The coprocessor must not change its state for an instruction that does not retire. This
// module tells it, with a commit transaction, when an offloaded instruction is either:
//   - killed (commit_kill = 1): it and all younger ones are dropped, or
//   - non-speculative (commit_kill = 0): it and all older ones will retire.
//
// Every instruction that completed its issue transaction (accepted or rejected) is covered by
// exactly one commit transaction. One transaction can cover several instructions.
//
// At most one transaction per cycle, by priority:
//   1. Flush of the scoreboard: kill the oldest pending instruction (so all of them).
//   2. Branch mispredict cancel (speculative scoreboard): kill the cancelled instruction.
//      In practice never used: the cancel only names an instruction issued on port 1, and
//      CV-X-IF instructions only issue on port 0. Kept as a safe default, checked by an assertion.
//   3. Safe point (batch, before the head): the safe prefix is the list of scoreboard entries,
//      from the head, that will all retire. An accepted instruction is safe as soon as it is
//      allocated. One commit_kill = 0 names the youngest pending accepted instruction of the
//      prefix and so covers all of them. A rejected instruction is never in the prefix (it
//      traps). Not sent while a trigger is pending on the head.
//   4. Head of the scoreboard: nothing older can kill it any more.
//      - accepted head: commit_kill = 0 (commit_kill = 1 only if it has an exception, which
//        cannot happen without the memory interface);
//      - rejected head: commit_kill = 0 too. It traps (illegal instruction) but the coprocessor
//        does not hold it, and commit_kill = 1 would also kill the younger instructions;
//      - wait while a trigger is about to fire on the head: the trap flushes it (priority 1).
//
// A transaction that loses the priority is sent in a later cycle. A coprocessor result only
// comes after the commit; the head of the scoreboard waits for it like for any other functional
// unit, so there is no deadlock.
`include "utils_macros.svh"

module cvxif_commit_ctrl #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type scoreboard_entry_t = logic,
    parameter type x_commit_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    // Flush of the whole scoreboard - CONTROLLER
    input logic flush_i,
    input logic [CVA6Cfg.XLEN-1:0] hart_id_i,
    // Issue transaction done for x_id_i - ISSUE_READ_OPERANDS
    input logic x_accepted_i,
    input logic x_rejected_i,
    input logic [CVA6Cfg.TRANS_ID_BITS-1:0] x_id_i,
    // Speculative scoreboard cancel (branch mispredict) - SCOREBOARD / EX_STAGE
    input logic cancel_i,
    input logic [CVA6Cfg.TRANS_ID_BITS-1:0] cancel_id_i,
    // Head of the scoreboard - SCOREBOARD
    input scoreboard_entry_t head_i,
    // Oldest entry that can still be killed, the safe point (assertion only) - SCOREBOARD
    input logic [CVA6Cfg.TRANS_ID_BITS-1:0] safe_id_i,
    input logic safe_id_valid_i,
    // Safe prefix: entries from the head that will all retire. Empty if the safe point is off
    // - SCOREBOARD
    input logic [CVA6Cfg.NR_SB_ENTRIES-1:0] safe_prefix_i,
    // A trigger will trap the head when it retires - COMMIT_STAGE
    input logic head_trigger_pending_i,
    // The head is an offloaded instruction waiting for its commit transaction - COMMIT_STAGE
    output logic head_offloaded_o,
    // Retirement of the scoreboard entries (assertion only) - COMMIT_STAGE
    input logic [CVA6Cfg.NrCommitPorts-1:0] commit_ack_i,
    input logic [CVA6Cfg.NrCommitPorts-1:0][CVA6Cfg.TRANS_ID_BITS-1:0] commit_id_i,
    // Commit interface - COPROCESSOR
    output logic commit_valid_o,
    output x_commit_t commit_o
);

  // Offloaded instructions waiting for their commit transaction, indexed by transaction id
  logic [CVA6Cfg.NR_SB_ENTRIES-1:0] pending_q, pending_d;  // issue transaction done
  logic [CVA6Cfg.NR_SB_ENTRIES-1:0] accepted_q, accepted_d;  // ... and accepted by the coprocessor
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] head_id, oldest_pending_id;
  logic any_pending;

  assign head_id = head_i.trans_id;
  assign head_offloaded_o = pending_q[head_id] && accepted_q[head_id];

  // Oldest pending instruction. The search starts at the scoreboard head, in program order.
  always_comb begin
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] k;
    any_pending       = 1'b0;
    oldest_pending_id = head_id;
    for (int unsigned i = 0; i < CVA6Cfg.NR_SB_ENTRIES; i++) begin
      k = head_id + CVA6Cfg.TRANS_ID_BITS'(i);
      if (!any_pending && pending_q[k]) begin
        any_pending       = 1'b1;
        oldest_pending_id = k;
      end
    end
  end

  // Youngest pending accepted instruction of the safe prefix. The prefix is contiguous from the
  // head, so the last hit in program order is the youngest.
  logic [CVA6Cfg.NR_SB_ENTRIES-1:0] batch_set;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] batch_id;
  logic batch_found;
  assign batch_set   = pending_q & accepted_q & safe_prefix_i;
  assign batch_found = |batch_set;
  always_comb begin
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] k;
    batch_id = head_id;
    for (int unsigned i = 0; i < CVA6Cfg.NR_SB_ENTRIES; i++) begin
      k = head_id + CVA6Cfg.TRANS_ID_BITS'(i);
      if (batch_set[k]) batch_id = k;
    end
  end

  // Ids marked non-speculative (commit_kill = 0) in this cycle
  logic [CVA6Cfg.NR_SB_ENTRIES-1:0] commit_clr;

  always_comb begin
    pending_d            = pending_q;
    accepted_d           = accepted_q;
    commit_clr           = '0;
    commit_valid_o       = 1'b0;
    commit_o.hartid      = hart_id_i;
    commit_o.id          = head_id;
    commit_o.commit_kill = 1'b0;

    if (flush_i) begin
      // Kill named after the oldest pending instruction, accepted or rejected. So every issued
      // instruction is killed. The coprocessor can also place an id it did not accept in order.
      if (any_pending) begin
        commit_valid_o       = 1'b1;
        commit_o.id          = oldest_pending_id;
        commit_o.commit_kill = 1'b1;
      end
      pending_d  = '0;
      accepted_d = '0;
    end else if (CVA6Cfg.SpeculativeSb && cancel_i && pending_q[cancel_id_i]) begin
      // Defensive only, never reached. A mispredict cancel names the instruction issued on port 1
      // with the branch. A CV-X-IF instruction only issues on port 0 (see the header). So
      // cancel_id_i is never a pending id, and the last assertion of this module checks it. If a
      // future issue policy breaks this, this branch still kills the wrong-path instruction
      // (commit_kill = 1) instead of leaving it pending.
      commit_valid_o         = 1'b1;
      commit_o.id            = cancel_id_i;
      commit_o.commit_kill   = 1'b1;
      pending_d[cancel_id_i] = 1'b0;
    end else if (!head_trigger_pending_i && batch_found) begin
      // Every entry of the safe prefix will retire. The youngest pending accepted one is
      // committed, and this covers every older one. This comes before the head commit. When the
      // prefix is not empty, it holds any pending accepted head, so the batch covers it too.
      commit_valid_o       = 1'b1;
      commit_o.id          = batch_id;
      commit_o.commit_kill = 1'b0;
      commit_clr           = batch_set;
      pending_d            = pending_q & ~commit_clr;
    end else if (pending_q[head_id] && !(head_trigger_pending_i && accepted_q[head_id])) begin
      // at the head of the scoreboard: no older instruction can kill it any more
      commit_valid_o       = 1'b1;
      commit_o.id          = head_id;
      commit_o.commit_kill = accepted_q[head_id] && head_i.ex.valid;
      pending_d[head_id]   = 1'b0;
      commit_clr[head_id]  = !commit_o.commit_kill;
    end
    if (!flush_i && (x_accepted_i || x_rejected_i)) begin
      pending_d[x_id_i]  = 1'b1;
      accepted_d[x_id_i] = x_accepted_i;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pending_q  <= '0;
      accepted_q <= '0;
    end else begin
      pending_q  <= pending_d;
      accepted_q <= accepted_d;
    end
  end

  //pragma translate_off
  // An accepted instruction sent with commit_kill = 0 must retire. No flush nor cancel may kill
  // it before the scoreboard acknowledges it. Its own retirement may raise a flush, for example a
  // debug single step after it. This is legal, so ids retired in the flush cycle are excluded.
  logic [CVA6Cfg.NR_SB_ENTRIES-1:0] committed_q, committed_d, retired;
  always_comb begin
    retired = '0;
    for (int unsigned i = 0; i < CVA6Cfg.NrCommitPorts; i++) begin
      if (commit_ack_i[i]) retired[commit_id_i[i]] = 1'b1;
    end
    committed_d = committed_q;
    // Every accepted id covered by a commit with commit_kill = 0. This is one id at the head, or
    // the whole batch at the safe point.
    committed_d = (committed_d | (commit_clr & accepted_q)) & ~retired;
    if (flush_i) committed_d = '0;
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) committed_q <= '0;
    else committed_q <= committed_d;
  end
  assert property (@(posedge clk_i) disable iff (!rst_ni) !(flush_i && |(committed_q & ~retired)))
  else
    `ASSERT_ERROR("[cvxif_commit_ctrl] flush kills an instruction committed with commit_kill = 0");
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      !(CVA6Cfg.SpeculativeSb && cancel_i && committed_q[cancel_id_i]))
  else `ASSERT_ERROR("[cvxif_commit_ctrl] cancel of an instruction committed with commit_kill = 0");
  // Every entry of the safe prefix is safe. A rejected instruction has an illegal instruction
  // exception, so it is never there. So every pending id of the prefix is accepted and covered
  // by the batch.
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      !(|(pending_q & ~accepted_q & safe_prefix_i)))
  else `ASSERT_ERROR("[cvxif_commit_ctrl] rejected CV-X-IF instruction before the safe point");
  // An accepted instruction is safe from its allocation. So a valid safe_id, which is issued and
  // not cancelled, never names a pending accepted one.
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      !(safe_id_valid_i && pending_q[safe_id_i] && accepted_q[safe_id_i]))
  else `ASSERT_ERROR("[cvxif_commit_ctrl] safe point on a pending accepted CV-X-IF instruction");
  // The cancel only names the instruction issued on port 1 with the mispredicted branch. A
  // CV-X-IF instruction only issues on port 0, so the cancel never hits a pending id.
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      !(CVA6Cfg.SpeculativeSb && cancel_i && pending_q[cancel_id_i]))
  else `ASSERT_ERROR("[cvxif_commit_ctrl] mispredict cancel of a pending CV-X-IF instruction");
  //pragma translate_on

endmodule
