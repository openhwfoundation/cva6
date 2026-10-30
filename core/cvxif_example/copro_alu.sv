// Copyright 2024 Thales DIS France SAS
// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Guillaume Chauvon, Thales - Original Author
//   Yannick Casamatta, Thales - Commit/kill table, stateful and long-latency instructions
//
// Description: Execution core of the example coprocessor (CV-X-IF v1.0.0 compliant).
//
// Accepted offloaded instructions are kept in an age-ordered table (circular buffer, oldest at
// head).
// - Commit interface: commit_kill = 0 marks the instruction and all older ones committed;
//   commit_kill = 1 kills the instruction and all newer ones that are not yet committed.
//   An id unknown to the table (e.g. rejected instruction): commit_kill = 1 kills every
//   uncommitted entry, commit_kill = 0 changes nothing (see the commit transaction below for the
//   processor properties relied on).
// - Two classes of operations (cvxif_instr_pkg::is_stateful_op), single or multi-cycle:
//   * stateless: executed speculatively from the issue (several long ones in flight at once, they
//     complete out of order); a killed one is simply dropped;
//   * stateful (coprocessor accumulator): started only once committed, in program order, one at a
//     time; a killed one never runs, so no undo is ever needed.
// - Result interface: exactly one result per accepted, committed instruction, never before its
//   commit, in any order (out of order allowed by the specification), held stable until
//   result_ready.
module copro_alu
  import cvxif_instr_pkg::*;
#(
    parameter int unsigned NrRgprPorts = 2,
    parameter int unsigned XLEN = 32,
    parameter type hartid_t = logic,
    parameter type id_t = logic,
    parameter type registers_t = logic,
    parameter int unsigned Depth = cvxif_instr_pkg::CoproQueueDepth,
    // Latency of MUL_LONG / MACC_LONG in the pipelined long unit
    parameter int unsigned LongLatency = 16
) (
    input  logic                  clk_i,
    input  logic                  rst_ni,
    // Issue: an accepted issue transaction (issue_valid && issue_ready && accept)
    input  logic                  issue_fire_i,
    input  registers_t            registers_i,
    input  opcode_t               opcode_i,
    input  hartid_t               hartid_i,
    input  id_t                   id_i,
    input  logic       [     4:0] rd_i,
    input  logic                  we_i,
    output logic                  full_o,
    // Commit interface (no ready: always accepted)
    input  logic                  commit_valid_i,
    input  hartid_t               commit_hartid_i,
    input  id_t                   commit_id_i,
    input  logic                  commit_kill_i,
    // Result interface
    output logic                  valid_o,
    input  logic                  ready_i,
    output logic       [XLEN-1:0] result_o,
    output hartid_t               hartid_o,
    output id_t                   id_o,
    output logic       [     4:0] rd_o,
    output logic                  we_o
);

  localparam int unsigned PtrW = (Depth > 1) ? $clog2(Depth) : 1;

  typedef struct packed {
    logic valid;  // entry holds an accepted, not killed, not yet answered instruction
    logic committed;  // commit transaction with commit_kill = 0 received (or implied)
    logic done;  // result computed
    logic applied;  // stateful effect applied on the accumulator
    logic sent;  // loaded in the result register
    opcode_t op;
    hartid_t hartid;
    id_t id;
    logic [4:0] rd;
    logic we;
    logic [XLEN-1:0] a;
    logic [XLEN-1:0] b;
    logic [XLEN-1:0] c;
    logic [XLEN-1:0] res;
    logic [6:0] cnt;  // remaining latency of the operation
  } entry_t;

  entry_t [Depth-1:0] tab_q, tab_n;
  logic [PtrW:0] head_q, head_n, tail_q, tail_n;  // extra bit: wrap
  logic [XLEN-1:0] acc_q, acc_n;

  // result register
  logic res_valid_q, res_valid_n;
  logic [PtrW-1:0] res_idx_q, res_idx_n;
  logic [XLEN-1:0] res_data_q, res_data_n;
  hartid_t res_hartid_q, res_hartid_n;
  id_t res_id_q, res_id_n;
  logic [4:0] res_rd_q, res_rd_n;
  logic res_we_q, res_we_n;

  assign valid_o  = res_valid_q;
  assign result_o = res_data_q;
  assign hartid_o = res_hartid_q;
  assign id_o     = res_id_q;
  assign rd_o     = res_rd_q;
  assign we_o     = res_we_q;

  function automatic logic [PtrW-1:0] idx(logic [PtrW:0] p);
    return p[PtrW-1:0];
  endfunction

  function automatic logic is_stateful(opcode_t op);
    return cvxif_instr_pkg::is_stateful_op(op);
  endfunction

  function automatic logic [6:0] latency(opcode_t op, logic [XLEN-1:0] b);
    unique case (op)
      MUL_LONG, MACC_LONG: return 7'(LongLatency);
      WAIT_LONG: return 7'(b[5:0]) + 7'd1;
      default: return 7'd0;
    endcase
  endfunction

  function automatic logic [XLEN-1:0] alu(opcode_t op, logic [XLEN-1:0] a, logic [XLEN-1:0] b,
                                          logic [XLEN-1:0] c);
    unique case (op)
      ADD, ADD_MULTI: return b + a;
      DOUBLE_RS1: return a + a;
      DOUBLE_RS2: return b + b;
      MADD_RS3_R4: return (NrRgprPorts == 3) ? (a + b + c) : (a + b);
      MSUB_RS3_R4: return (NrRgprPorts == 3) ? (a - b - c) : (a - b);
      NMADD_RS3_R4: return (NrRgprPorts == 3) ? ~(a + b + c) : ~(a + b);
      NMSUB_RS3_R4: return (NrRgprPorts == 3) ? ~(a - b - c) : ~(a - b);
      ADD_RS3_R: return (NrRgprPorts == 3) ? (c + b + a) : (b + a);
      MUL_LONG: return a * b;
      WAIT_LONG: return a;
      default: return '0;  // NOP
    endcase
  endfunction

  assign full_o = (tail_q - head_q) == (PtrW + 1)'(Depth);

  always_comb begin
    logic [PtrW-1:0] k;
    logic [  PtrW:0] p;
    logic found, stateful_seen, picked;
    logic [PtrW:0] kpos;

    tab_n        = tab_q;
    head_n       = head_q;
    tail_n       = tail_q;
    acc_n        = acc_q;
    res_valid_n  = res_valid_q;
    res_idx_n    = res_idx_q;
    res_data_n   = res_data_q;
    res_hartid_n = res_hartid_q;
    res_id_n     = res_id_q;
    res_rd_n     = res_rd_q;
    res_we_n     = res_we_q;

    // ---- result handshake: free the entry
    if (res_valid_q && ready_i) begin
      tab_n[res_idx_q].valid = 1'b0;
      res_valid_n = 1'b0;
    end

    // ---- execution of the entries already in the table (latency countdown)
    //      stateless operations run speculatively from issue; stateful ones only start once
    //      committed (non-speculative), like a store at the head of a load/store unit
    for (int unsigned i = 0; i < Depth; i++) begin
      if (tab_q[i].valid && !tab_q[i].done && (tab_q[i].cnt != 0) && (!is_stateful(
              tab_q[i].op
          ) || tab_q[i].committed)) begin
        tab_n[i].cnt = tab_q[i].cnt - 7'd1;
      end
      // non-stateful operations: result when the latency has elapsed
      if (tab_q[i].valid && !tab_q[i].done && (tab_q[i].cnt == 0) && !is_stateful(
              tab_q[i].op
          )) begin
        tab_n[i].res  = alu(tab_q[i].op, tab_q[i].a, tab_q[i].b, tab_q[i].c);
        tab_n[i].done = 1'b1;
      end
    end

    // ---- stateful operations: the oldest not yet applied one, once committed (and its long part
    //      finished for MACC_LONG), in program order, one per cycle
    stateful_seen = 1'b0;
    for (int unsigned i = 0; i < Depth; i++) begin
      p = head_q + (PtrW + 1)'(i);
      k = idx(p);
      if ((p != tail_q) && ((p - head_q) < (tail_q - head_q)) && !stateful_seen && tab_q[k].valid
          && is_stateful(
              tab_q[k].op
          ) && !tab_q[k].applied) begin
        stateful_seen = 1'b1;
        if (tab_q[k].committed && (tab_q[k].cnt == 0)) begin
          unique case (tab_q[k].op)
            ACC_SET: begin
              acc_n = tab_q[k].a;
              tab_n[k].res = '0;
            end
            ACC_ADD: begin
              acc_n = acc_q + tab_q[k].a;
              tab_n[k].res = acc_q + tab_q[k].a;
            end
            ACC_GET: tab_n[k].res = acc_q;
            MACC_LONG: begin
              acc_n = acc_q + tab_q[k].a * tab_q[k].b;
              tab_n[k].res = acc_q + tab_q[k].a * tab_q[k].b;
            end
            default: ;
          endcase
          tab_n[k].applied = 1'b1;
          tab_n[k].done    = 1'b1;
        end
      end
    end

    // ---- issue: allocate at the tail (the decoder only accepts when not full)
    if (issue_fire_i) begin
      tab_n[idx(
        tail_q
      )] =
      '{
          valid: 1'b1,
          committed: 1'b0,
          done: 1'b0,
          applied: 1'b0,
          sent: 1'b0,
          op: opcode_i,
          hartid: hartid_i,
          id: id_i,
          rd: we_i ? rd_i : 5'd0,
          we: we_i,
          a: registers_i[0],
          b: (NrRgprPorts > 1) ? registers_i[1] : '0,
          c: (NrRgprPorts > 2) ? registers_i[NrRgprPorts-1] : '0,
          res: '0,
          cnt: latency(opcode_i, (NrRgprPorts > 1) ? registers_i[1] : '0)
      };
      tail_n = tail_q + 1'b1;
    end

    // ---- commit transaction (may target the instruction issued in this same cycle)
    if (commit_valid_i) begin
      found = 1'b0;
      kpos  = head_q;
      for (int unsigned i = 0; i < Depth; i++) begin
        p = head_q + (PtrW + 1)'(i);
        if (!found && ((p - head_q) < (tail_n - head_q)) && tab_n[idx(
                p
            )].valid && (tab_n[idx(
                p
            )].id == commit_id_i) && (tab_n[idx(
                p
            )].hartid == commit_hartid_i)) begin
          found = 1'b1;
          kpos  = p;
        end
      end
      // CV-X-IF v1.0.0 commit-interface#4: "A coprocessor must be tolerant to any possible
      // commit.id, whether this represents an in-flight instruction or not." An id absent from
      // the table (e.g. a rejected instruction) is handled as follows; ids cannot be compared
      // raw (they wrap, and the core wraps them modulo its scoreboard size), so the rule relies
      // on these properties of the processor (CVA6):
      // - commit_kill = 1, unknown id: the core kills on a flush the OLDEST pending instruction,
      //   so every uncommitted entry of the table is the same age or younger -> kill them all
      //   (kpos stays at head_q);
      // - commit_kill = 0, unknown id: the core commits in order, so all older offloaded
      //   instructions were covered by an earlier commit and younger ones stay speculative
      //   -> nothing to mark.
      if (!commit_kill_i) begin
        if (found) begin
          // this instruction and all older ones are no longer speculative
          for (int unsigned i = 0; i < Depth; i++) begin
            p = head_q + (PtrW + 1)'(i);
            if ((p - head_q) <= (kpos - head_q) && ((p - head_q) < (tail_n - head_q))) begin
              tab_n[idx(p)].committed = 1'b1;
            end
          end
        end
      end else begin
        // kill this instruction (or, unknown id, the oldest one) and all newer ones that are not
        // committed
        for (int unsigned i = 0; i < Depth; i++) begin
          p = head_q + (PtrW + 1)'(i);
          if ((p - head_q) >= (kpos - head_q) && ((p - head_q) < (tail_n - head_q)) && !tab_n[idx(
                  p
              )].committed) begin
            tab_n[idx(p)].valid = 1'b0;
          end
        end
      end
    end

    // ---- load the result register with a finished, committed entry (out of order allowed)
    if (!res_valid_n) begin
      picked = 1'b0;
      for (int unsigned i = 0; i < Depth; i++) begin
        p = head_q + (PtrW + 1)'(i);
        k = idx(p);
        if (!picked && ((p - head_q) < (tail_q - head_q)) && tab_n[k].valid && tab_n[k].committed
            && tab_n[k].done && !tab_n[k].sent) begin
          picked        = 1'b1;
          tab_n[k].sent = 1'b1;
          res_valid_n   = 1'b1;
          res_idx_n     = k;
          res_data_n    = tab_n[k].res;
          res_hartid_n  = tab_n[k].hartid;
          res_id_n      = tab_n[k].id;
          res_rd_n      = tab_n[k].rd;
          res_we_n      = tab_n[k].we;
        end
      end
    end

    // ---- retire freed entries at the head, and shrink the tail over killed entries
    for (int unsigned i = 0; i < Depth; i++) begin
      if ((head_n != tail_n) && !tab_n[idx(head_n)].valid) head_n = head_n + 1'b1;
    end
    for (int unsigned i = 0; i < Depth; i++) begin
      if ((head_n != tail_n) && !tab_n[idx(tail_n-1'b1)].valid) tail_n = tail_n - 1'b1;
    end
  end

  always_ff @(posedge clk_i, negedge rst_ni) begin
    if (~rst_ni) begin
      tab_q        <= '0;
      head_q       <= '0;
      tail_q       <= '0;
      acc_q        <= '0;
      res_valid_q  <= 1'b0;
      res_idx_q    <= '0;
      res_data_q   <= '0;
      res_hartid_q <= '0;
      res_id_q     <= '0;
      res_rd_q     <= '0;
      res_we_q     <= 1'b0;
    end else begin
      tab_q        <= tab_n;
      head_q       <= head_n;
      tail_q       <= tail_n;
      acc_q        <= acc_n;
      res_valid_q  <= res_valid_n;
      res_idx_q    <= res_idx_n;
      res_data_q   <= res_data_n;
      res_hartid_q <= res_hartid_n;
      res_id_q     <= res_id_n;
      res_rd_q     <= res_rd_n;
      res_we_q     <= res_we_n;
    end
  end

endmodule
