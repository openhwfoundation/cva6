//-----------------------------------------------------------------------------
// Copyright 2024 Robert Bosch GmbH
//
// SPDX-License-Identifier: SHL-0.51
//
// Original Author: Coralie Allioux - Robert Bosch France SAS
//-----------------------------------------------------------------------------

module pmp_data_if
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    input logic clk_i,
    input logic rst_ni,
    // The physical address is checked this cycle: a valid translation without
    // exception - LSU
    input logic check_i,
    // Physical address of the access - LSU
    input logic [CVA6Cfg.PLEN-1:0] paddr_i,
    // The access is a store - LSU
    input logic is_store_i,
    // The access is an HLVX, which reads instruction memory - LSU
    input logic hlvx_inst_i,
    // Privilege level of the access - CSR
    input riscv::priv_lvl_t ld_st_priv_lvl_i,
    // PMP configuration - CSR
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    // PMP addresses - CSR
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,
    // The checked access may not be done: access fault - LSU
    output logic access_fault_o
);
  logic data_allow_o;

  // Wires to PMP checks
  riscv::pmp_access_t pmp_access_type;

  logic no_locked_data;

  // The instruction fetch is checked in the frontend (pmp_fetch_check)

  //  HLVX reads instruction memory, so the region must be executable as well
  //  as readable; checking it as a plain load lets an execute-only region be
  //  read, and a no-execute one be fetched from.
  always_comb begin : access_type
    if (is_store_i) begin
      pmp_access_type = riscv::ACCESS_WRITE;
    end else if (hlvx_inst_i) begin
      pmp_access_type = riscv::pmp_access_t'(riscv::ACCESS_READ | riscv::ACCESS_EXEC);
    end else begin
      pmp_access_type = riscv::ACCESS_READ;
    end
  end

  // Load/store PMP check
  pmp #(
      .CVA6Cfg(CVA6Cfg)
  ) i_pmp_data (
      .addr_i       (paddr_i),
      .priv_lvl_i   (ld_st_priv_lvl_i),
      .access_type_i(pmp_access_type),
      // Configuration
      .conf_addr_i  (pmpaddr_i),
      .conf_i       (pmpcfg_i),
      .allow_o      (data_allow_o)
  );

  assign access_fault_o = check_i && !data_allow_o;

  // ----------------
  // Assert for PMPs
  // ----------------

  // pragma translate_off
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      no_locked_data <= 1'b0;
    end else begin
      if (ld_st_priv_lvl_i == riscv::PRIV_LVL_M) begin
        no_locked_data <= 1'b1;
        for (int i = 0; i < CVA6Cfg.NrPMPEntries; i++) begin
          if (pmpcfg_i[i].locked && pmpcfg_i[i].addr_mode != riscv::OFF) begin
            no_locked_data <= no_locked_data & 1'b0;
          end else no_locked_data <= no_locked_data & 1'b1;
        end
        if (no_locked_data == 1'b1) assert (data_allow_o == 1'b1);
      end
    end
  end

  // pragma translate_on
endmodule
