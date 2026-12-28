// Copyright 2026 OpenHW Group
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/

// The CV-X-IF commit transaction makes an offloaded instruction
// non-speculative. Issue alone is insufficient: an older scoreboard entry may
// still raise an exception. The oldest entry can be released before its result
// is available, which also supports coprocessors that wait for commit before
// returning a result.
module cvxif_commit_ctrl #(
    parameter int unsigned NrEntries = 4,
    parameter int unsigned NrCommitPorts = 1,
    parameter int unsigned IdWidth = $clog2(NrEntries),
    parameter int unsigned HartWidth = 32,
    parameter type x_commit_t = logic
) (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic [HartWidth-1:0] hart_id_i,
    input  logic issue_accept_i,
    input  logic issue_reject_i,
    input  logic [IdWidth-1:0] issue_id_i,
    input  logic [IdWidth-1:0] head_id_i,
    input  logic head_drop_i,
    input  logic head_exception_i,
    input  logic flush_i,
    input  logic [NrCommitPorts-1:0] retire_valid_i,
    input  logic [NrCommitPorts-1:0][IdWidth-1:0] retire_id_i,
    output logic issue_allow_o,
    output logic commit_valid_o,
    output x_commit_t commit_o
);
  logic [NrEntries-1:0] pending_q, pending_d;
  logic [NrEntries-1:0] released_q, released_d;
  logic [NrEntries-1:0] kill_q, kill_d, kill_candidates;
  logic [IdWidth-1:0] kill_head_q, kill_head_d, kill_base;
  logic cancel_head, start_kill;
  logic kill_found;
  logic [IdWidth-1:0] kill_id;

  assign cancel_head = pending_q[head_id_i] && !released_q[head_id_i] && head_drop_i;
  assign start_kill = (flush_i || cancel_head) && kill_q == '0;
  // Drain one kill per accepted issue, before reusing any CV-X-IF ID.
  assign issue_allow_o = !flush_i && !cancel_head && kill_q == '0;

  // Keep the scoreboard age order even when transaction IDs wrap around.
  always_comb begin
    logic [IdWidth-1:0] scan_id;
    kill_candidates = start_kill ? pending_q & ~released_q : kill_q;
    kill_base = start_kill ? head_id_i : kill_head_q;
    kill_found = 1'b0;
    kill_id = '0;
    for (int unsigned offset = 0; offset < NrEntries; offset++) begin
      scan_id = kill_base + IdWidth'(offset);
      if (!kill_found && kill_candidates[scan_id]) begin
        kill_found = 1'b1;
        kill_id = scan_id;
      end
    end
  end

  always_comb begin
    pending_d = pending_q;
    released_d = released_q;
    kill_d = kill_candidates;
    kill_head_d = start_kill ? head_id_i : kill_head_q;
    commit_valid_o = 1'b0;
    commit_o = '0;
    commit_o.hartid = hart_id_i;

    for (int unsigned port = 0; port < NrCommitPorts; port++) begin
      if (retire_valid_i[port]) begin
        pending_d[retire_id_i[port]] = 1'b0;
        released_d[retire_id_i[port]] = 1'b0;
      end
    end

    if (flush_i) begin
      pending_d = '0;
      released_d = '0;
    end else begin
      if (cancel_head) pending_d &= released_q;
      if (issue_accept_i) begin
        pending_d[issue_id_i] = 1'b1;
        released_d[issue_id_i] = 1'b0;
      end
    end

    if (kill_found) begin
      commit_valid_o = 1'b1;
      commit_o.id = kill_id;
      commit_o.commit_kill = 1'b1;
      kill_d[kill_id] = 1'b0;
    end else if (!flush_i && !cancel_head) begin
      // CV-X-IF requires a transaction for rejected issues as well.
      // Keep the previous no-op, non-kill transaction for that unknown ID.
      if (issue_reject_i) begin
        commit_valid_o = 1'b1;
        commit_o.id = issue_id_i;
        commit_o.commit_kill = 1'b0;
      end else if (pending_q[head_id_i] && !released_q[head_id_i] && !head_exception_i) begin
        commit_valid_o = 1'b1;
        commit_o.id = head_id_i;
        released_d[head_id_i] = 1'b1;
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pending_q <= '0;
      released_q <= '0;
      kill_q <= '0;
      kill_head_q <= '0;
    end else begin
      pending_q <= pending_d;
      released_q <= released_d;
      kill_q <= kill_d;
      kill_head_q <= kill_head_d;
    end
  end

  // pragma translate_off
  initial begin
    assert (NrEntries == (1 << IdWidth));
  end
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      commit_valid_o && !commit_o.commit_kill |->
      ((issue_reject_i && commit_o.id == issue_id_i) ||
       (pending_q[commit_o.id] && commit_o.id == head_id_i && !head_drop_i && !flush_i)));
  // pragma translate_on
endmodule
