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
// Description: PC generation of the frontend
//
// Gives the address fetched in this cycle to the fetch interface
// (frontend_fetch_vipt, virtually indexed, or frontend_fetch_phys,
// physical) and holds the next one
// (next_pc_q). next_pc_q moves to the next fetch block when the fetch
// interface takes the address (advance_i), else the same address is
// presented again.
//
// A redirection replaces both the address of this cycle and next_pc_q; the
// debug request replaces next_pc_q only. When several come in the same
// cycle, the last one in this order wins: boot address, prediction, next
// fetch block (past the address of this cycle, which may be the predicted
// target), refetch, misprediction, xRET, trap, commit flush, debug.

module frontend_pcgen
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Next PC when reset - SUBSYSTEM
    input logic [CVA6Cfg.VLEN-1:0] boot_addr_i,
    // Redirect to the target of a prediction - BP
    input logic redirect_predict_i,
    // Target of the prediction - BP
    input logic [CVA6Cfg.VLEN-1:0] predict_addr_i,
    // Redirect to fetch again a dropped fetch block or a fetch that missed the ITLB - FETCH_IF
    input logic redirect_refetch_i,
    // Address fetched again - FETCH_IF
    input logic [CVA6Cfg.VLEN-1:0] refetch_vaddr_i,
    // Redirect to the resolved target of a mispredicted branch - EXECUTE
    input logic redirect_mispredict_i,
    // Resolved target of the mispredicted branch - EXECUTE
    input logic [CVA6Cfg.VLEN-1:0] mispredict_addr_i,
    // Redirect to the return address of an xRET - CSR
    input logic redirect_eret_i,
    // Return address of the xRET - CSR
    input logic [CVA6Cfg.VLEN-1:0] epc_i,
    // Redirect to the trap vector - COMMIT/CSR
    input logic redirect_trap_i,
    // Trap vector base address - CSR
    input logic [CVA6Cfg.VLEN-1:0] trap_vector_base_i,
    // Redirect after the instruction in commit, to it when it is halted - CONTROLLER/COMMIT
    input logic redirect_commit_i,
    // PC of the instruction in commit - COMMIT
    input logic [CVA6Cfg.VLEN-1:0] pc_commit_i,
    // The commit is halted: redirect to the instruction in commit itself - CONTROLLER
    input logic commit_halted_i,
    // Redirect to the debug halt address - CSR
    input logic redirect_debug_i,
    // The fetch of this cycle is issued, move to the next block - FETCH_IF
    input logic advance_i,
    // Address fetched this cycle - FETCH_IF
    output logic [CVA6Cfg.VLEN-1:0] fetch_vaddr_o
);

  // Bits of a fetch block address
  localparam int unsigned BLOCK_ADDR_BITS = CVA6Cfg.VLEN - CVA6Cfg.FETCH_ALIGN_BITS;

  // Address fetched in the next cycle unless a redirection replaces it
  logic [CVA6Cfg.VLEN-1:0] next_pc_d, next_pc_q;
  // First cycle out of reset: the address fetched is boot_addr_i, not next_pc_q
  logic boot_addr_pending_q;
  // CSR and AMO instructions, which request this flush, have no compressed
  // form: the next PC is PC + 4, or the PC itself when the commit is halted
  logic [CVA6Cfg.VLEN-1:0] commit_next_pc;
  assign commit_next_pc = pc_commit_i + (commit_halted_i ? '0 : {{CVA6Cfg.VLEN - 3{1'b0}}, 3'b100});

  always_comb begin : next_pc_select
    automatic logic [CVA6Cfg.VLEN-1:0] fetch_vaddr;
    // boot_addr_i is loaded through a flag set by the reset, not by the
    // asynchronous reset of next_pc_q: some tools reject a non-constant
    // value in an asynchronous reset, even when the top level ties it off
    if (boot_addr_pending_q) begin
      next_pc_d   = boot_addr_i;
      fetch_vaddr = boot_addr_i;
    end else begin
      fetch_vaddr = next_pc_q;
      next_pc_d   = next_pc_q;
    end
    // Branch prediction
    if (redirect_predict_i) begin
      fetch_vaddr = predict_addr_i;
      next_pc_d   = predict_addr_i;
    end
    // Next fetch block, after the address of this cycle
    if (advance_i) begin
      next_pc_d = {
        fetch_vaddr[CVA6Cfg.VLEN-1:CVA6Cfg.FETCH_ALIGN_BITS] + BLOCK_ADDR_BITS'(1),
        {CVA6Cfg.FETCH_ALIGN_BITS{1'b0}}
      };
    end
    // Refetch: the address is older than the fetch of the previous cycle,
    // so it overrides the prediction and the next fetch block
    if (redirect_refetch_i) begin
      next_pc_d   = refetch_vaddr_i;
      fetch_vaddr = refetch_vaddr_i;
    end
    // Misprediction
    if (redirect_mispredict_i) begin
      next_pc_d   = mispredict_addr_i;
      fetch_vaddr = mispredict_addr_i;
    end
    // Return from trap
    if (redirect_eret_i) begin
      next_pc_d   = epc_i;
      fetch_vaddr = epc_i;
    end
    // Exception or interrupt
    if (redirect_trap_i) begin
      next_pc_d   = trap_vector_base_i;
      fetch_vaddr = trap_vector_base_i;
    end
    // Flush after a CSR side effect or a fence: after the instruction in
    // commit
    if (redirect_commit_i) begin
      next_pc_d   = commit_next_pc;
      fetch_vaddr = commit_next_pc;
    end
    // Debug request: the halt address of the debug module, from the next
    // cycle on
    if (CVA6Cfg.DebugEn && redirect_debug_i)
      next_pc_d = CVA6Cfg.DmBaseAddress[CVA6Cfg.VLEN-1:0] + CVA6Cfg.HaltAddress[CVA6Cfg.VLEN-1:0];
    fetch_vaddr_o = fetch_vaddr;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      boot_addr_pending_q <= 1'b1;
      next_pc_q           <= '0;
    end else begin
      boot_addr_pending_q <= 1'b0;
      next_pc_q           <= next_pc_d;
    end
  end

endmodule
