// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright 2026 Thales DIS France SAS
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
//   Yannick Casamatta, Thales - Original Author
//   Florian Zaruba, ETH Zurich - Original code from frontend.sv
//
// Description: Branch prediction of the frontend
//
// Predicts each port of the realigner from the pre-decode of instr_scan and
// from the BHT and BTB entries of the row store (frontend_bp_tables):
//   branch: BHT; with no valid BHT entry, taken when backward
//   jal:    always taken, target = pc + imm
//   jalr:   BTB target, not predicted without a valid entry
//   return: RAS top entry, not predicted when the stack is empty
// The lowest predicted port redirects the fetch to its target. While a
// predicted instruction waits for the instruction queue (hold_redirect_i),
// the fetch already went to its target and is not redirected again.
//
// The RAS is pushed (call) or popped (return) only when the instruction is
// pushed into the instruction queue (committed_i), never on a flush: a
// prediction that is not dispatched leaves the stack unchanged. The
// prediction of each port carries the RAS checkpoint that a misprediction of
// the instruction restores (see ras). See the "Frontend" chapter of the
// design manual (frontend_bp).

module frontend_bp
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic,
    parameter type bp_resolve_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,

    // Controls
    // Empty the RAS - CONTROLLER
    input logic flush_bp_i,
    // Nothing is pushed into the instruction queue - FRONTEND
    input logic flush_i,
    // A predicted instruction waits for the instruction queue: the fetch
    // was already redirected to its target - DISPATCH
    input logic hold_redirect_i,

    // Realigned instructions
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

    // Resolved branches
    // Resolved control flow instruction - EX_STAGE
    input bp_resolve_t resolved_branch_i,

    // Prediction
    // Redirect the fetch to predict_address_o - PCGEN
    output logic redirect_o,
    // Target of the lowest predicted instruction - PCGEN
    output logic [CVA6Cfg.VLEN-1:0] predict_address_o,
    // Prediction of each realigned instruction - DISPATCH
    output branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict_o,

    // RAS
    // The instruction pushes or pops the RAS - DISPATCH
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] ras_operation_o,
    // No checkpoint of the RAS is free - DISPATCH
    output logic ras_checkpoint_full_o,
    // The checkpoint each instruction restores is valid - DISPATCH
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] ras_checkpoint_valid_o,
    // Checkpoint each instruction restores - DISPATCH
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.RAS_CKPT_ID_BITS-1:0] ras_checkpoint_id_o
);

  localparam type btb_prediction_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] target_address;
  };

  // BHT and BTB entry of each port
  bht_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] bht_prediction;
  btb_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] btb_prediction;
  // RAS prediction
  logic ras_top_valid;
  logic [CVA6Cfg.VLEN-1:0] ras_top_addr;

  logic ras_push, ras_pop;
  logic [CVA6Cfg.VLEN-1:0] ras_push_addr;

  logic [CVA6Cfg.VLEN-1:0] predict_address;
  cf_t [CVA6Cfg.NrInstrRealignPort-1:0] control_flow_type;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] prediction_valid;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] taken;

  // The instruction of the port pushes or pops the RAS. The dispatch stops
  // after it, so at most one RAS operation, and one checkpoint, per cycle.
  logic [CVA6Cfg.NrInstrRealignPort-1:0] ras_operation;
  // Prediction of each realigned instruction
  branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] branch_predict;
  // No checkpoint is free, and checkpoint each instruction pushed restores
  logic ras_checkpoint_full;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] ras_checkpoint_valid;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.RAS_CKPT_ID_BITS-1:0] ras_checkpoint_id;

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
    ras_operation = '0;

    for (int i = CVA6Cfg.NrInstrRealignPort - 1; i >= 0; i--) begin
      ras_operation[i] = is_call_i[i] || (is_return_i[i] && ras_top_valid);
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
    for (int i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
      if (committed_i[i] && is_call_i[i]) begin
        ras_push = 1'b1;
        ras_push_addr = addr_i[i+1];
      end
      if (committed_i[i] && is_return_i[i] && ras_top_valid) begin
        ras_pop = 1'b1;
      end
    end
    // Nothing is pushed into the queue on a flush
    if (flush_i) begin
      ras_push = 1'b0;
      ras_pop  = 1'b0;
    end
  end

  // While a predicted instruction waits for the instruction queue, the fetch
  // was already redirected to its target: do not redirect again.
  assign redirect_o = |prediction_valid && !hold_redirect_i;
  assign predict_address_o = predict_address;
  assign ras_operation_o = ras_operation;
  assign branch_predict_o = branch_predict;
  assign ras_checkpoint_full_o = ras_checkpoint_full;
  assign ras_checkpoint_valid_o = ras_checkpoint_valid;
  assign ras_checkpoint_id_o = ras_checkpoint_id;

  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_port_prediction
    assign bht_prediction[i] = bht_i[i];
    assign btb_prediction[i].valid = btb_valid_i[i];
    assign btb_prediction[i].target_address = btb_target_i[i];
  end

  // --------------------
  // RAS
  // --------------------
  if (CVA6Cfg.RASDepth == 0) begin : gen_no_ras
    assign ras_top_valid = 1'b0;
    assign ras_top_addr = '0;
    assign ras_checkpoint_full = 1'b0;
    assign ras_checkpoint_valid = '0;
    assign ras_checkpoint_id = '0;
  end else begin : gen_ras
    ras #(
        .CVA6Cfg     (CVA6Cfg),
        .bp_resolve_t(bp_resolve_t)
    ) i_ras (
        .clk_i,
        .rst_ni,
        .flush_bp_i              (flush_bp_i),
        .flush_frontend_i        (flush_i),
        .push_i                  (ras_push),
        .pop_i                   (ras_pop),
        .push_addr_i             (ras_push_addr),
        .top_valid_o             (ras_top_valid),
        .top_addr_o              (ras_top_addr),
        .dispatch_ras_operation_i(ras_operation & committed_i),
        .checkpoint_full_o       (ras_checkpoint_full),
        .checkpoint_valid_o      (ras_checkpoint_valid),
        .checkpoint_id_o         (ras_checkpoint_id),
        .resolved_branch_i       (resolved_branch_i)
    );
  end

endmodule
