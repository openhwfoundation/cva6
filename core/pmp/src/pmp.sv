// Copyright 2019 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Author: Moritz Schneider, ETH Zurich
// Date: 2.10.2019
// Description: purely combinatorial PMP unit (with extraction for more complex configs such as NAPOT)

module pmp
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Input
    input logic [CVA6Cfg.PLEN-1:0] addr_i,
    input riscv::pmp_access_t access_type_i,
    input riscv::priv_lvl_t priv_lvl_i,
    // Configuration
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] conf_addr_i,
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] conf_i,
    input riscv::mseccfg_t mseccfg_i,
    // Output
    output logic allow_o
);
  // Permissions of an entry when mseccfg.MML is set
  function automatic logic [2:0] mml_perm(riscv::pmpcfg_t cfg, logic m_mode);
    logic shared;
    shared = !cfg.access_type.r && cfg.access_type.w;
    if (cfg.locked && &cfg.access_type) return riscv::ACCESS_READ;
    if (shared && cfg.locked)
      return (m_mode && cfg.access_type.x) ? (riscv::ACCESS_READ | riscv::ACCESS_EXEC) :
          riscv::ACCESS_EXEC;
    if (shared)
      return (m_mode || cfg.access_type.x) ? (riscv::ACCESS_READ | riscv::ACCESS_WRITE) :
          riscv::ACCESS_READ;
    return (m_mode == cfg.locked) ? cfg.access_type : 3'b000;
  endfunction

  // if there are no PMPs we can always grant the access.
  if (CVA6Cfg.NrPMPEntries > 0) begin : gen_pmp
    logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] match;

    for (genvar i = 0; i < CVA6Cfg.NrPMPEntries; i++) begin
      logic [CVA6Cfg.PLEN-3:0] conf_addr_prev;

      if (i == 0) begin : gen_first
        assign conf_addr_prev = '0;
      end else begin : gen_rest
        assign conf_addr_prev = conf_addr_i[i-1];
      end

      pmp_entry #(
          .CVA6Cfg(CVA6Cfg)
      ) i_pmp_entry (
          .addr_i          (addr_i),
          .conf_addr_i     (conf_addr_i[i]),
          .conf_addr_prev_i(conf_addr_prev),
          .conf_addr_mode_i(conf_i[i].addr_mode),
          .match_o         (match[i])
      );
    end

    always_comb begin
      int i;
      logic [2:0] perm;

      allow_o = 1'b0;
      perm    = '0;
      for (i = 0; i < CVA6Cfg.NrPMPEntries; i++) begin
        // the lowest-numbered matching entry decides, whether it is locked or not
        if (match[i]) begin
          // an unlocked entry does not restrict M mode
          if (priv_lvl_i == riscv::PRIV_LVL_M && !conf_i[i].locked) allow_o = 1'b1;
          // in S or U mode, or for a locked entry, the R/W/X bits apply
          else if ((access_type_i & conf_i[i].access_type) != access_type_i) allow_o = 1'b0;
          else allow_o = 1'b1;
          if (CVA6Cfg.Smepmp && mseccfg_i.mml) begin
            perm    = mml_perm(conf_i[i], priv_lvl_i == riscv::PRIV_LVL_M);
            allow_o = (access_type_i & perm) == access_type_i;
          end
          break;
        end
      end
      if (i == CVA6Cfg.NrPMPEntries) begin  // no PMP entry matched the address
        // allow all accesses from M-mode for no pmp match, unless denied by Smepmp
        if (priv_lvl_i == riscv::PRIV_LVL_M)
          allow_o = !(CVA6Cfg.Smepmp && (mseccfg_i.mmwp || (mseccfg_i.mml && access_type_i[2])));
        // disallow accesses for all other modes
        else
          allow_o = 1'b0;
      end
    end
  end else assign allow_o = 1'b1;

endmodule
