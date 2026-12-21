// Copyright 2024 Robert Bosch GmbH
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
//   Olivier Betschi, Robert Bosch - Original code from pmp_data_if.sv
//
// Description: Access check of an instruction fetch
//
// Combinational, instantiated in the fetch block: frontend_fetch_vipt
// checks in the tag phase, frontend_fetch_phys in the request phase. The
// physical address of the fetch must be in an
// execute region of the PMA and allowed for execution by the PMP at the
// current privilege level, otherwise the fetch raises an instruction access
// fault. Only the verdict is given: the fetch block builds the exception,
// and gives priority to a fault of the translation, whose physical address
// is meaningless.

module pmp_fetch_check
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // The physical address is checked this cycle - FETCH_IF
    input logic check_i,
    // Physical address of the fetch - FETCH_IF
    input logic [CVA6Cfg.PLEN-1:0] paddr_i,
    // Privilege level of the fetch - CSR
    input riscv::priv_lvl_t priv_lvl_i,
    // PMP configuration - CSR
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    // PMP addresses - CSR
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,
    // Machine security configuration - CSR
    input riscv::mseccfg_t mseccfg_i,
    // The checked address may not be fetched - FETCH_IF
    output logic access_fault_o
);

  logic match_any_execute_region;
  logic pmp_allow;

  assign match_any_execute_region = config_pkg::is_inside_execute_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, paddr_i}
  );

  pmp #(
      .CVA6Cfg(CVA6Cfg)
  ) i_pmp (
      .addr_i       (paddr_i),
      .priv_lvl_i   (priv_lvl_i),
      .access_type_i(riscv::ACCESS_EXEC),
      .conf_addr_i  (pmpaddr_i),
      .conf_i       (pmpcfg_i),
      .mseccfg_i    (mseccfg_i),
      .allow_o      (pmp_allow)
  );

  assign access_fault_o = check_i && !(match_any_execute_region && pmp_allow);

endmodule
