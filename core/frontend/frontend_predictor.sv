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
//
// Description: Branch predictor of the frontend
//
// Groups the two stateful blocks of the branch prediction behind one input
// and one output struct (bp_i / bp_o, bp_types.svh):
//   frontend_bp_tables  BHT and BTB, read once per fetch block from the
//                       address of the fetch block in flight; the row is kept
//                       in the row store when the realigner accepts the block,
//                       and each port of the realigner reads its entry there.
//   frontend_bp         Prediction of each port, and RAS.
// The frontend of a core instantiates it or, with DclsCommonBP,
// dcls_common_bp instantiates it once for the two cores of a DCLS: the same
// module in both places keeps the two wirings identical.

module frontend_predictor #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic,
    parameter type bp_resolve_t = logic,
    // Inputs and outputs (bp_types.svh): one struct each, so that the
    // predictor can be shared by the two cores of a DCLS
    parameter type bp_inputs_t = logic,
    parameter type bp_outputs_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // From the frontend - FRONTEND
    input bp_inputs_t bp_i,
    // To the frontend - FRONTEND
    output bp_outputs_t bp_o
);

  // --------------------
  // Tables
  // --------------------
  ariane_pkg::bht_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] bht;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] btb_valid;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] btb_target;

  frontend_bp_tables #(
      .CVA6Cfg     (CVA6Cfg),
      .bp_resolve_t(bp_resolve_t)
  ) i_frontend_bp_tables (
      .clk_i,
      .rst_ni,
      .flush_bp_i       (bp_i.flush_predictors),
      .debug_mode_i     (bp_i.debug_mode),
      .lookup_addr_i    (bp_i.lookup_addr),
      .push_valid_i     (bp_i.push_valid),
      .push_addr_i      (bp_i.push_addr),
      .valid_i          (bp_i.valid),
      .addr_i           (bp_i.addr[CVA6Cfg.NrInstrRealignPort-1:0]),
      .bht_o            (bht),
      .btb_valid_o      (btb_valid),
      .btb_target_o     (btb_target),
      .resolved_branch_i(bp_i.resolved_branch)
  );

  // --------------------
  // Prediction and RAS
  // --------------------
  frontend_bp #(
      .CVA6Cfg            (CVA6Cfg),
      .branchpredict_sbe_t(branchpredict_sbe_t)
  ) i_frontend_bp (
      .clk_i,
      .rst_ni,
      .flush_bp_i       (bp_i.flush_predictors),
      .flush_i          (bp_i.flush),
      .resolved_i       (bp_i.resolved_branch.valid),
      .predict_i        (bp_i.resolved_branch.valid && !bp_i.resolved_branch.is_mispredict),
      .hold_redirect_i  (bp_i.hold_redirect),
      .addr_i           (bp_i.addr),
      .is_branch_i      (bp_i.is_branch),
      .is_jump_i        (bp_i.is_jump),
      .is_jalr_i        (bp_i.is_jalr),
      .is_return_i      (bp_i.is_return),
      .is_call_i        (bp_i.is_call),
      .imm_i            (bp_i.imm),
      .bht_i            (bht),
      .btb_valid_i      (btb_valid),
      .btb_target_i     (btb_target),
      .committed_i      (bp_i.committed),
      .redirect_o       (bp_o.redirect),
      .predict_address_o(bp_o.predict_address),
      .branch_predict_o (bp_o.branch_predict)
  );

endmodule
