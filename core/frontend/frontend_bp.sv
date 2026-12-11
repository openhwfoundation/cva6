// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright 2026 Thales France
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
//   Florian Zaruba, ETH Zurich - Original code from frontend.sv
//
// Description: Branch prediction of the frontend
//
// Predicts each realigned instruction from its pre-decode (instr_scan) and
// from its BHT and BTB entries (rows read at fetch time and stored for the
// block by frontend_bp_tables):
//   branch: BHT; with no valid BHT entry, backward branches are taken
//   jal:    always taken, target = pc + imm
//   jalr:   BTB
//   return: RAS
// The lowest port with a prediction redirects the fetch to its target.
// While a predicted instruction waits for the instruction queue
// (hold_redirect_i), the fetch is not redirected again.
//
// RAS: pushed (call) or popped (return) only when the instruction is pushed
// into the instruction queue (committed_i). A push or pop behind a control
// flow instruction pushed into the queue and not resolved yet is speculative.
// The realigner may hold an instruction several cycles before it is pushed,
// so the speculation is counted on the instructions pushed, not on those
// seen. The RAS (ras.sv) checkpoints its state at the first speculative push
// or pop, rewinds to it on a flush or a misprediction (flush_i), and drops it
// when the instructions that were unresolved and older than that first
// speculative push or pop have resolved correctly.

module frontend_bp
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Empty the RAS - CONTROLLER
    input logic flush_bp_i,
    // Nothing is pushed into the instruction queue - FRONTEND
    input logic flush_i,
    // A branch resolved - EXECUTE
    input logic resolved_i,
    // A branch resolved and was correctly predicted - EXECUTE
    input logic predict_i,
    // A predicted instruction waits for the queue, the fetch is already redirected - DISPATCH
    input logic hold_redirect_i,
    // Address of each realigned instruction, and of the next one - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort:0][CVA6Cfg.VLEN-1:0] addr_i,
    // Conditional branch - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] is_branch_i,
    // jal - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] is_jump_i,
    // jalr that is not a return - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] is_jalr_i,
    // Return - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] is_return_i,
    // Call - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] is_call_i,
    // Offset of a branch or a jal - INSTR_SCAN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] imm_i,
    // BHT entry of each realigned instruction - BP_TABLES
    input ariane_pkg::bht_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] bht_i,
    // The BTB entry of each realigned instruction is valid - BP_TABLES
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] btb_valid_i,
    // Target of the BTB entry of each realigned instruction - BP_TABLES
    input logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] btb_target_i,
    // Instruction pushed into the instruction queue - DISPATCH
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] committed_i,
    // Redirect the fetch to predict_address_o - PCGEN
    output logic redirect_o,
    // Target of the lowest predicted instruction - PCGEN
    output logic [CVA6Cfg.VLEN-1:0] predict_address_o,
    // Prediction of each realigned instruction - DISPATCH
    output branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict_o
);

  localparam type btb_prediction_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] target_address;
  };

  // Entry of the RAS (ras.sv)
  localparam type ras_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] ra;
  };

  // BHT and BTB entry of each port
  bht_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] bht_prediction;
  btb_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] btb_prediction;
  // RAS prediction
  logic ras_top_valid;
  logic [CVA6Cfg.VLEN-1:0] ras_top_addr;

  logic ras_push, ras_pop;
  logic [CVA6Cfg.VLEN-1:0] ras_push_addr;
  // Control flow instructions pushed into the queue and not resolved yet.
  // They resolve in order in the branch unit, so a misprediction or a flush
  // leaves none. Saturates: an error only costs RAS predictions.
  localparam int unsigned MaxUnresolved = CVA6Cfg.INSTR_QUEUE_FIFO_DEPTH + CVA6Cfg.NR_SB_ENTRIES +
      2 * CVA6Cfg.NrInstrRealignPort;
  localparam int unsigned UnresolvedBits = $clog2(MaxUnresolved + 1);
  logic [UnresolvedBits-1:0] unresolved_d, unresolved_q;
  // The RAS operation of this cycle follows an unresolved one
  logic ras_speculative;
  // Unresolved instructions older than the first speculative RAS operation
  // since the checkpoint was saved; 0 when the RAS holds no checkpoint
  logic [UnresolvedBits-1:0] checkpoint_older_d, checkpoint_older_q;
  // The RAS drops its checkpoint
  logic ras_predict;

  logic [CVA6Cfg.VLEN-1:0] predict_address;
  cf_t [CVA6Cfg.NrInstrRealignPort-1:0] control_flow_type;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] prediction_valid;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] taken;

  // Prediction of each realigned instruction
  branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict;

  // --------------------
  // Selection
  // --------------------
  // The ports are scanned from the highest down: the target of the lowest
  // predicted instruction is the one left in predict_address.
  always_comb begin
    taken = '0;
    predict_address = '0;
    branch_predict = '0;

    for (int i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) control_flow_type[i] = ariane_pkg::NoCF;
    for (int i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) prediction_valid[i] = 1'b0;

    ras_push = 1'b0;
    ras_pop = 1'b0;
    ras_push_addr = '0;
    ras_speculative = 1'b0;
    unresolved_d = unresolved_q;
    if (resolved_i && unresolved_q != 0) unresolved_d = unresolved_q - 1;
    // They resolve in order: each correct resolution is one of the older ones
    ras_predict = predict_i && (checkpoint_older_q == 1);
    checkpoint_older_d = checkpoint_older_q;
    if (predict_i && checkpoint_older_q != 0) checkpoint_older_d = checkpoint_older_q - 1;

    for (int i = CVA6Cfg.NrInstrRealignPort - 1; i >= 0; i--) begin
      unique case ({
        is_branch_i[i], is_return_i[i], is_jump_i[i], is_jalr_i[i]
      })
        4'b0000: ;  // not a control flow instruction
        // jalr: the target comes from the BTB
        4'b0001: begin
          control_flow_type[i] = ariane_pkg::JumpR;
          if (CVA6Cfg.BTBEntries != 0 && btb_prediction[i].valid) begin
            predict_address = btb_prediction[i].target_address;
            prediction_valid[i] = 1'b1;
          end
        end
        // jal: always taken
        4'b0010: begin
          taken[i] = 1'b1;
          control_flow_type[i] = ariane_pkg::Jump;
          prediction_valid[i] = 1'b1;
        end
        // return
        4'b0100: begin
          // An empty stack predicts nothing and keeps predict_address, the
          // target of a higher predicted port
          if (ras_top_valid) predict_address = ras_top_addr;
          control_flow_type[i] = ariane_pkg::Return;
          prediction_valid[i]  = ras_top_valid;
        end
        // branch: BHT when it holds an entry, otherwise taken if backward
        4'b1000: begin
          if (bht_prediction[i].valid) begin
            taken[i] = bht_prediction[i].taken;
          end else begin
            taken[i] = imm_i[i][CVA6Cfg.VLEN-1];
          end
          if (taken[i]) begin
            control_flow_type[i] = ariane_pkg::Branch;
            prediction_valid[i]  = 1'b1;
          end
        end
        default: ;
      endcase
      // Target of a jal or of a taken branch
      if (taken[i]) begin
        predict_address = addr_i[i] + imm_i[i];
      end

      branch_predict[i].valid = prediction_valid[i];
      branch_predict[i].cf = control_flow_type[i];
      branch_predict[i].predict_address = predict_address;
    end
    // Only an instruction pushed into the queue pushes or pops the RAS; a call
    // pushes its return address. A return that is also a call replaces the
    // top entry.
    // The operation is speculative when an unresolved instruction precedes
    // it: an older one, or a lower port of the same cycle.
    for (int i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
      if (committed_i[i] && is_call_i[i]) begin
        ras_push = 1'b1;
        ras_push_addr = addr_i[i+1];
        ras_speculative = ras_speculative || (unresolved_d != 0);
        if (checkpoint_older_d == 0) checkpoint_older_d = unresolved_d;
      end
      if (committed_i[i] && is_return_i[i] && ras_top_valid) begin
        ras_pop = 1'b1;
        ras_speculative = ras_speculative || (unresolved_d != 0);
        if (checkpoint_older_d == 0) checkpoint_older_d = unresolved_d;
      end
      if (committed_i[i] && (is_branch_i[i] || is_jump_i[i] || is_jalr_i[i] || is_return_i[i]) &&
          unresolved_d != UnresolvedBits'(MaxUnresolved)) begin
        unresolved_d = unresolved_d + 1;
      end
    end
    // Nothing is pushed into the queue on a flush
    if (flush_i) begin
      ras_push = 1'b0;
      ras_pop = 1'b0;
      ras_speculative = 1'b0;
      unresolved_d = '0;
      checkpoint_older_d = '0;
    end
    if (flush_bp_i) checkpoint_older_d = '0;
  end

  // While a predicted instruction waits for the instruction queue, the fetch
  // was already redirected to its target: do not redirect again.
  assign redirect_o = |prediction_valid && !hold_redirect_i;
  assign predict_address_o = predict_address;
  assign branch_predict_o = branch_predict;

  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_port_prediction
    assign bht_prediction[i] = bht_i[i];
    assign btb_prediction[i].valid = btb_valid_i[i];
    assign btb_prediction[i].target_address = btb_target_i[i];
  end

  // --------------------
  // RAS
  // --------------------
  if (CVA6Cfg.RASDepth == 0) begin : gen_no_ras
    assign ras_top_valid      = 1'b0;
    assign ras_top_addr       = '0;
    assign unresolved_q       = '0;
    assign checkpoint_older_q = '0;
  end else begin : gen_ras
    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (~rst_ni) begin
        unresolved_q       <= '0;
        checkpoint_older_q <= '0;
      end else begin
        unresolved_q       <= unresolved_d;
        checkpoint_older_q <= checkpoint_older_d;
      end
    end

    ras_t ras_top;

    // flush_i already includes a misprediction (flush_dispatch); speculative_i
    // is raised only with a push or pop, so the RAS checkpoints its state at
    // the first speculative push or pop
    ras #(
        .CVA6Cfg(CVA6Cfg),
        .ras_t  (ras_t)
    ) i_ras (
        .clk_i,
        .rst_ni,
        .flush_bp_i   (flush_bp_i),
        .flush_i      (flush_i),
        .speculative_i(ras_speculative),
        .predict_i    (ras_predict),
        .mispredict_i (1'b0),
        .push_i       (ras_push),
        .pop_i        (ras_pop),
        .addr_i       (ras_push_addr),
        .addr_o       (ras_top)
    );

    assign ras_top_valid = ras_top.valid;
    assign ras_top_addr  = ras_top.ra;
  end

endmodule
