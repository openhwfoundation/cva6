// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Description: Hand-off of the realigned instructions to the instruction queue
//
// Chooses which realigned instructions are pushed into the instruction
// queue in this cycle: the complete instructions on the first ports, up to
// the room left in the queue (NrInstrQueuePushPort at most).
//
// Rules:
//   - nothing after a predicted taken instruction is pushed; once it is
//     pushed, the realigner is emptied.
//   - if the queue cannot take the predicted instruction yet, its
//     prediction is kept here and the fetch is not redirected again
//     (prediction_pending_o) until it is pushed.
//
// Ports, by group: clock, reset and flush; realigned instructions and their
// prediction; instruction queue; realigner controls.

module frontend_dispatch
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Forget the pending prediction - FRONTEND
    input logic flush_i,

    // Realigned instructions
    // Instruction is complete - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] realign_valid_i,
    // Prediction of each realigned instruction - BP
    input branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict_i,

    // Instruction queue
    // Room in the instruction queue for each push port - INSTR_QUEUE
    input logic [CVA6Cfg.NrInstrQueuePushPort-1:0] queue_push_ready_i,
    // No room in the instruction queue for the target of a predicted taken
    // instruction - INSTR_QUEUE
    input logic queue_target_full_i,
    // Instruction pushed into the instruction queue - INSTR_QUEUE, BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] queue_push_o,
    // Prediction pushed with the instruction - INSTR_QUEUE
    output branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict_o,

    // Realigner controls
    // Instructions taken from the realigner - REALIGN
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] realign_pop_o,
    // Empty the realigner once the popped instructions are taken - REALIGN
    output logic realign_flush_after_pop_o,
    // The fetch is already redirected for a predicted instruction waiting
    // for the queue: the fetch block pushed in the cycle the realigner is
    // emptied is the predicted target and is kept - BP, REALIGN, FRONTEND
    output logic prediction_pending_o
);

  localparam int unsigned NR_PORTS = CVA6Cfg.NrInstrRealignPort;

  logic [NR_PORTS-1:0] queue_ready;
  // Instructions popped from the realigner this cycle
  logic [NR_PORTS-1:0] pop;
  // One-hot port of the predicted instruction waiting for the queue, and
  // its prediction; zero when no prediction is pending
  logic [NR_PORTS-1:0] pending_port_d, pending_port_q;
  branchpredict_sbe_t pending_branch_predict_d, pending_branch_predict_q;
  // The predicted instruction is pushed: empty the realigner
  logic flush_realign;

  // The ports beyond the push ports are never ready
  always_comb begin
    queue_ready = '0;
    queue_ready[CVA6Cfg.NrInstrQueuePushPort-1:0] = queue_push_ready_i;
  end

  // The instruction of the port is predicted taken: by the kept prediction
  // while one is pending, else by the predictor
  logic [NR_PORTS-1:0] predicted;
  always_comb begin
    for (int unsigned i = 0; i < NR_PORTS; i++) begin
      predicted[i] = (|pending_port_q) ? pending_port_q[i] : branch_predict_i[i].valid;
    end
  end

  // Complete instructions the queue has room for. An instruction waiting for
  // room or a target in the queue holds the ones after it.
  always_comb begin
    pop = '0;
    for (int i = 0; i < NR_PORTS; i++) begin
      if (predicted[i] && queue_target_full_i) break;
      if (realign_valid_i[i] && queue_ready[i]) pop[i] = 1'b1;
    end
  end

  localparam int unsigned POP_COUNT_BITS = $clog2(NR_PORTS + 1);
  logic [POP_COUNT_BITS-1:0] pop_count;
  always_comb begin
    pop_count = '0;
    for (int unsigned i = 0; i < NR_PORTS; i++) begin
      pop_count += POP_COUNT_BITS'(pop[i]);
    end
  end

  always_comb begin
    flush_realign = 1'b0;
    branch_predict_o = '0;
    pending_port_d = pending_port_q;
    pending_branch_predict_d = pending_branch_predict_q;
    if (|pending_port_q) begin
      // The predicted instruction moves down the ports as the ones before it are taken
      pending_port_d = pending_port_q >> pop_count;
      for (int unsigned i = 0; i < NR_PORTS; i++) begin
        if (pending_port_q[i]) begin
          branch_predict_o[i] = pending_branch_predict_q;
        end
      end
      if (!(|pending_port_d)) begin
        // The predicted instruction is taken
        flush_realign = 1'b1;
        pending_branch_predict_d = '0;
      end
    end else begin
      branch_predict_o = branch_predict_i;
      for (int unsigned i = 0; i < NR_PORTS; i++) begin
        if (branch_predict_i[i].valid) begin
          if (pop[i]) begin
            pending_port_d = '0;
            pending_branch_predict_d = '0;
            flush_realign = 1'b1;
          end else begin
            pending_branch_predict_d = branch_predict_i[i];
            pending_port_d = (NR_PORTS'(1) << i) >> pop_count;
          end
          break;
        end
      end
    end
    // Nothing past a predicted instruction is pushed. The realigner still
    // pops the blocks of those instructions: they are dropped when the
    // realigner is emptied, once the predicted instruction is pushed.
    queue_push_o = '0;
    for (int unsigned i = 0; i < NR_PORTS; i++) begin
      queue_push_o[i] = pop[i];
      if (branch_predict_o[i].valid) begin
        break;
      end
    end
  end

  assign realign_pop_o = pop;
  assign realign_flush_after_pop_o = flush_realign;
  assign prediction_pending_o = |pending_port_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      pending_port_q <= '0;
      pending_branch_predict_q <= '0;
    end else begin
      if (flush_i) begin
        pending_port_q <= '0;
        pending_branch_predict_q <= '0;
      end else begin
        pending_port_q <= pending_port_d;
        pending_branch_predict_q <= pending_branch_predict_d;
      end
    end
  end

endmodule
