// Copyright 2026 Thales France
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Valentin Thomazic, Thales - Original Author
//   Yannick Casamatta, Thales
//
// Description: Branch prediction common to the two cores of a DCLS
//
// With DclsCommonBP, one frontend_predictor (BHT, BTB, row store and RAS)
// serves the two cores. The main core drives it and takes its outputs. The
// shadow core runs DCLS_DELAY cycles behind: it takes the same outputs
// through a DCLS_DELAY-cycle shift register and never drives the predictor,
// so each core sees the predictions at the same point of its execution.
// Each core keeps its own realigner and instr_scan.

module dcls_common_bp #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic,
    parameter type bp_resolve_t = logic,
    parameter type bp_inputs_t = logic,
    parameter type bp_outputs_t = logic,
    parameter int unsigned DCLS_DELAY = 1
) (
    input logic clk_i,
    input logic rst_ni,
    // MAIN
    input bp_inputs_t from_main_i,
    output bp_outputs_t to_main_o,
    // SHADOW
    output bp_outputs_t to_shadow_o
);
  frontend_predictor #(
      .CVA6Cfg            (CVA6Cfg),
      .branchpredict_sbe_t(branchpredict_sbe_t),
      .bp_resolve_t       (bp_resolve_t),
      .bp_inputs_t        (bp_inputs_t),
      .bp_outputs_t       (bp_outputs_t)
  ) i_frontend_predictor (
      .clk_i,
      .rst_ni,
      .bp_i(from_main_i),
      .bp_o(to_main_o)
  );

  shift_reg #(
      .dtype(bp_outputs_t),
      .Depth(DCLS_DELAY)
  ) i_dcls_bp_output_delay (
      .clk_i,
      .rst_ni,
      .d_i(to_main_o),
      .d_o(to_shadow_o)
  );
endmodule
