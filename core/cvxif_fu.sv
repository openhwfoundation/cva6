// Copyright 2024 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Original Author: Guillaume Chauvon

// Functional Unit for the CoreV-X-Interface
// Pass-through of the CV-X-IF result interface to the CVXIF writeback port.
// Coprocessor-rejected instructions do not come here: issue_read_operands
// raises an illegal-instruction exception at issue and the scoreboard
// completes them at allocation.


module cvxif_fu
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type x_result_t = logic
) (
    // CVXIF result transaction ID - ISSUE_STAGE
    output logic      [CVA6Cfg.TRANS_ID_BITS-1:0] x_trans_id_o,
    // CVXIF FU result - ISSUE_STAGE
    output logic      [         CVA6Cfg.XLEN-1:0] x_result_o,
    // CVXIF result valid - ISSUE_STAGE
    output logic                                  x_valid_o,
    // CVXIF write enable - ISSUE_STAGE
    output logic                                  x_we_o,
    // CVXIF destination register - ISSUE_STAGE
    output logic      [                      4:0] x_rd_o,
    // CVXIF result interface
    input  logic                                  result_valid_i,
    input  x_result_t                             result_i,
    output logic                                  result_ready_o
);

  assign result_ready_o = 1'b1;

  // Result signals
  assign x_valid_o = result_valid_i;
  assign x_result_o = result_i.data;
  assign x_trans_id_o = result_i.id;
  assign x_we_o = result_i.we;
  assign x_rd_o = result_i.rd;

endmodule
