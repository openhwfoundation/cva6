// Copyright 2026 OpenHW Group
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0

// Standalone regression: verilator --binary --timing --top-module
// cvxif_commit_ctrl_tb core/cvxif_commit_ctrl.sv
// verif/tests/custom/cv_xif/cvxif_commit_ctrl_tb.sv
module cvxif_commit_ctrl_tb;
  typedef struct packed {
    logic [31:0] hartid;
    logic [1:0] id;
    logic commit_kill;
  } x_commit_t;

  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic rst_n;
  logic issue_accept;
  logic issue_reject;
  logic issue_allow;
  logic [1:0] issue_id, head_id;
  logic head_drop, head_exception, flush;
  logic retire_valid;
  logic [1:0] retire_id;
  logic commit_valid;
  x_commit_t commit;

  cvxif_commit_ctrl #(
      .NrEntries(4),
      .NrCommitPorts(1),
      .IdWidth(2),
      .HartWidth(32),
      .x_commit_t(x_commit_t)
  ) dut (
      .clk_i(clk),
      .rst_ni(rst_n),
      .hart_id_i(32'd0),
      .issue_accept_i(issue_accept),
      .issue_reject_i(issue_reject),
      .issue_id_i(issue_id),
      .head_id_i(head_id),
      .head_drop_i(head_drop),
      .head_exception_i(head_exception),
      .flush_i(flush),
      .retire_valid_i(retire_valid),
      .retire_id_i(retire_id),
      .issue_allow_o(issue_allow),
      .commit_valid_o(commit_valid),
      .commit_o(commit)
  );

  task automatic tick();
    @(posedge clk);
    #1;
  endtask

  initial begin
    rst_n = 1'b0;
    issue_accept = 1'b0;
    issue_reject = 1'b0;
    issue_id = '0;
    head_id = '0;
    head_drop = 1'b0;
    head_exception = 1'b0;
    flush = 1'b0;
    retire_valid = 1'b0;
    retire_id = '0;
    tick();
    rst_n = 1'b1;

    // A younger accepted offload must not receive commit while an older
    // instruction can still fault. Flush kills that offload instead.
    issue_accept = 1'b1;
    issue_id = 2'd1;
    tick();
    issue_accept = 1'b0;
    if (commit_valid) $fatal(1, "younger offload committed before the head");
    flush = 1'b1;
    #1;
    if (!commit_valid || !commit.commit_kill || commit.id != 2'd1)
      $fatal(1, "flush did not kill the younger offload");
    tick();
    flush = 1'b0;
    #1;
    if (commit_valid) $fatal(1, "commit repeated after flush");

    // The head is released before a result is returned. A stateful
    // coprocessor can then produce its result without deadlocking.
    head_id = 2'd2;
    issue_accept = 1'b1;
    issue_id = 2'd2;
    tick();
    issue_accept = 1'b0;
    issue_reject = 1'b1;
    issue_id = 2'd3;
    #1;
    if (!commit_valid || commit.commit_kill || commit.id != 2'd3)
      $fatal(1, "rejected issue did not get its own commit transaction");
    tick();
    issue_reject = 1'b0;
    #1;
    if (!commit_valid || commit.commit_kill || commit.id != 2'd2)
      $fatal(1, "head offload was not released");
    tick();
    if (commit_valid) $fatal(1, "release repeated while awaiting result");
    retire_valid = 1'b1;
    retire_id = 2'd2;
    tick();
    retire_valid = 1'b0;

    // A cancelled speculative scoreboard entry must be killed, then
    // removed without waiting for a coprocessor result.
    head_id = 2'd3;
    head_exception = 1'b1;
    issue_accept = 1'b1;
    issue_id = 2'd3;
    tick();
    issue_accept = 1'b0;
    head_exception = 1'b0;
    head_drop = 1'b1;
    #1;
    if (issue_allow) $fatal(1, "new offload allowed while sending kill");
    if (!commit_valid || !commit.commit_kill || commit.id != 2'd3)
      $fatal(1, "cancelled offload was not killed");
    tick();
    head_drop = 1'b0;
    #1;
    if (commit_valid) $fatal(1, "kill repeated");

    // Across ID wraparound, each outstanding issue gets its own kill in
    // scoreboard age order. New issues wait while the kills drain.
    head_id = 2'd2;
    issue_accept = 1'b1;
    issue_id = 2'd3;
    tick();
    issue_id = 2'd0;
    tick();
    issue_accept = 1'b0;
    flush = 1'b1;
    #1;
    if (!commit_valid || !commit.commit_kill || commit.id != 2'd3)
      $fatal(1, "wrapped kill did not name the oldest offload");
    tick();
    flush = 1'b0;
    #1;
    if (!commit_valid || !commit.commit_kill || commit.id != 2'd0 || issue_allow)
      $fatal(1, "younger wrapped offload was not killed before new issue");
    tick();
    if (commit_valid || !issue_allow) $fatal(1, "kill drain did not complete");
    $display("cvxif_commit_ctrl_tb PASS");
    $finish;
  end
endmodule
