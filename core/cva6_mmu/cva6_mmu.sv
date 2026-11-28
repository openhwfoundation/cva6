// Copyright (c) 2018 ETH Zurich and University of Bologna.
// Copyright (c) 2021 Thales.
// Copyright (c) 2022 Bruno Sá and Zero-Day Labs.
// Copyright (c) 2024 PlanV Technology
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Author: Angela Gonzalez, PlanV Technology
//         Salman Azam, PlanV Technology - Common Frontend/LSU translation interface, combinational LSU response
//
// Date: 26/02/2024
//
// Description: Memory Management Unit for CVA6, contains TLB and
//              address translation unit. SV32 SV39 and SV39x4 as defined in RISC-V
//              privilege specification 1.11-WIP.
//              This module is an merge of the MMU Sv39 developed
//              by Florian Zaruba, the MMU Sv32 developed by Sebastien Jacq and the MMU Sv39x4 developed by Bruno Sá.


module cva6_mmu
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg           = config_pkg::cva6_cfg_empty,
    parameter type                   mmu_areq_t        = logic,
    parameter type                   mmu_arsp_t        = logic,
    parameter type                   ypb_mmu_ptw_req_t = logic,
    parameter type                   ypb_mmu_ptw_rsp_t = logic,
    parameter type                   exception_t       = logic,
    parameter int unsigned           HYP_EXT           = 0

) (
    input logic clk_i,
    input logic rst_ni,
    input logic flush_i,
    input logic enable_translation_i,
    input logic enable_g_translation_i,
    input logic en_ld_st_translation_i,  // enable virtual memory translation for load/stores
    input logic en_ld_st_g_translation_i,  // enable G-Stage translation for load/stores
    // IF interface
    input mmu_areq_t fetch_areq_i,
    output mmu_arsp_t fetch_arsp_o,
    // LSU interface
    // this is a more minimalistic interface because the actual addressing logic is handled
    // in the LSU as we distinguish load and stores, what we do here is simple address translation
    // Translation request and response: the response is combinational, in the cycle of
    // the request. On a DTLB miss the requester keeps its request until the
    // page table walk is done. lsu_dtlb_hit_o belongs to the same request.
    input mmu_areq_t lsu_areq_i,  // request address translation: req + vaddr
    output mmu_arsp_t lsu_arsp_o,  // translation valid + paddr + exception
    output logic lsu_dtlb_hit_o,  // DTLB hit of the request, 1 when translation is off
    input exception_t misaligned_ex_i,
    input logic [31:0] lsu_tinst_i,  // transformed instruction in
    input logic lsu_is_store_i,  // the translation is requested by a store
    output logic csr_hs_ld_st_inst_o,  // hyp load store instruction

    // General control signals
    input riscv::priv_lvl_t priv_lvl_i,
    input logic v_i,
    input riscv::priv_lvl_t ld_st_priv_lvl_i,
    input logic ld_st_v_i,
    input logic sum_i,
    input logic vs_sum_i,
    input logic mxr_i,
    input logic vmxr_i,
    input logic hlvx_inst_i,
    input logic hs_ld_st_inst_i,
    // input logic flag_mprv_i,
    input logic [CVA6Cfg.PPNW-1:0] satp_ppn_i,
    input logic [CVA6Cfg.PPNW-1:0] vsatp_ppn_i,
    input logic [CVA6Cfg.PPNW-1:0] hgatp_ppn_i,

    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_i,
    input logic [CVA6Cfg.ASID_WIDTH-1:0] vs_asid_i,
    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_to_be_flushed_i,
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_i,
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_to_be_flushed_i,
    input logic [CVA6Cfg.VLEN-1:0] vaddr_to_be_flushed_i,
    input logic [CVA6Cfg.GPLEN-1:0] gpaddr_to_be_flushed_i,

    input logic flush_tlb_i,
    input logic flush_tlb_vvma_i,
    input logic flush_tlb_gvma_i,
    // Shared TLB is busy processing a multi-cycle flush
    output logic shared_tlb_flush_busy_o,
    input logic mbe_i,  // data endianness of the processor

    // Performance counters
    output logic             itlb_miss_o,
    output logic             dtlb_miss_o,
    // PTW memory interface
    output ypb_mmu_ptw_req_t ypb_mmu_ptw_req_o,
    input  ypb_mmu_ptw_rsp_t ypb_mmu_ptw_rsp_i,
    // PMP

    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0]                   pmpcfg_i,
    input logic           [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i
);

  // memory management, pte for cva6
  localparam type pte_cva6_t = struct packed {
    logic n;
    logic [8:0] reserved;
    logic [CVA6Cfg.PPNW-1:0] ppn;  // PPN length for
    logic [1:0] rsw;
    logic d;
    logic a;
    logic g;
    logic u;
    logic x;
    logic w;
    logic r;
    logic v;
  };

  localparam type tlb_update_cva6_t = struct packed {
    logic valid;
    logic is_napot_64k;  // Svnapot: Flag indicating a 64KiB NAPOT page
    logic [CVA6Cfg.PtLevels-2:0][HYP_EXT:0] is_page;
    logic [CVA6Cfg.VpnLen-1:0] vpn;
    logic [CVA6Cfg.ASID_WIDTH-1:0] asid;
    logic [CVA6Cfg.VMID_WIDTH-1:0] vmid;
    logic [HYP_EXT*2:0] v_st_enbl;  // v_i,g-stage enabled, s-stage enabled
    pte_cva6_t content;
    pte_cva6_t g_content;
  };

  logic iaccess_err;  // insufficient privilege to access this instruction page
  logic i_g_st_access_err;  // insufficient privilege at g stage to access this instruction page
  logic daccess_err;  // insufficient privilege to access this data page
  logic dload_perm_err;  // load from pages that are neither readable nor made readable by MXR
  logic canonical_addr_check;  // canonical check on the virtual address for SV39
  logic d_g_st_access_err;  // insufficient privilege to access this data page
  logic g_load_exec_as_read_ok;
  logic g_load_access_ok;
  logic hlvx_x_err;  // HLVX on a DTLB hit whose VS-stage leaf is not executable
  logic ptw_active;  // PTW is currently walking a page table
  logic walking_instr;  // PTW is walking because of an ITLB miss
  logic ptw_error;  // PTW threw an exception
  logic ptw_error_at_g_st;  // PTW threw an exception at the G-Stage
  logic ptw_err_at_g_int_st;  // PTW threw an exception at the G-Stage during S-Stage translation
  logic ptw_access_exception;  // PTW threw an access exception (PMPs)
  logic [CVA6Cfg.PLEN-1:0] ptw_bad_paddr;  // PTW page fault bad physical addr
  logic [CVA6Cfg.GPLEN-1:0] ptw_bad_gpaddr;  // PTW guest page fault bad guest physical addr

  logic [CVA6Cfg.VLEN-1:0] update_vaddr, shared_tlb_vaddr;

  tlb_update_cva6_t update_itlb, update_dtlb, update_shared_tlb;

  logic [CVA6Cfg.VLEN-1:0] shared_tlb_vaddr_prev, fetch_vaddr_prev, lsu_vaddr_prev;
  logic new_fetch_req, new_lsu_req, new_ptw_req;

  logic                               itlb_lu_access;
  logic                               fetch_noncanonical;
  pte_cva6_t                          itlb_content;
  pte_cva6_t                          itlb_g_content;
  logic      [  CVA6Cfg.PtLevels-2:0] itlb_is_page;
  logic      [      CVA6Cfg.PPNW-1:0] final_fetch_ppn;
  logic                               itlb_lu_hit;
  logic      [     CVA6Cfg.GPLEN-1:0] itlb_gpaddr;
  logic      [CVA6Cfg.ASID_WIDTH-1:0] itlb_lu_asid;

  logic                               dtlb_lu_access;
  pte_cva6_t                          dtlb_content;
  pte_cva6_t                          dtlb_g_content;
  logic      [  CVA6Cfg.PtLevels-2:0] dtlb_is_page;
  logic      [CVA6Cfg.ASID_WIDTH-1:0] dtlb_lu_asid;
  logic                               dtlb_lu_hit;
  logic      [     CVA6Cfg.GPLEN-1:0] dtlb_gpaddr;

  logic shared_tlb_access, shared_tlb_miss;
  logic shared_tlb_hit, itlb_req;
  logic aborted_ptw_req;

  // Assignments

  // With translation on, a fetch from a non-canonical address raises a page
  // fault without a walk: it does not look up the TLBs
  assign fetch_noncanonical = enable_translation_i &&
      !((&fetch_areq_i.vaddr[CVA6Cfg.VLEN-1:CVA6Cfg.SV-1]) == 1'b1 ||
        (|fetch_areq_i.vaddr[CVA6Cfg.VLEN-1:CVA6Cfg.SV-1]) == 1'b0);
  assign itlb_lu_access = fetch_areq_i.req && !fetch_noncanonical;
  assign dtlb_lu_access = lsu_areq_i.req & !misaligned_ex_i.valid;
  assign lsu_dtlb_hit_o = (en_ld_st_translation_i || en_ld_st_g_translation_i) ? dtlb_lu_hit : 1'b1;
  assign itlb_lu_asid = v_i ? vs_asid_i : asid_i;
  assign dtlb_lu_asid = (ld_st_v_i || flush_tlb_vvma_i) ? vs_asid_i : asid_i;

  assign new_fetch_req = fetch_areq_i.vaddr == fetch_vaddr_prev ? '0 : '1;
  assign new_lsu_req = lsu_areq_i.vaddr == lsu_vaddr_prev ? '0 : '1;
  assign new_ptw_req = shared_tlb_vaddr == shared_tlb_vaddr_prev ? '0 : shared_tlb_access && !shared_tlb_hit;

  cva6_tlb #(
      .CVA6Cfg          (CVA6Cfg),
      .pte_cva6_t       (pte_cva6_t),
      .tlb_update_cva6_t(tlb_update_cva6_t),
      .TLB_ENTRIES      (CVA6Cfg.InstrTlbEntries),
      .HYP_EXT          (HYP_EXT)
  ) i_itlb (
      .clk_i         (clk_i),
      .rst_ni        (rst_ni),
      .flush_i       (flush_tlb_i),
      .flush_vvma_i  (flush_tlb_vvma_i),
      .flush_gvma_i  (flush_tlb_gvma_i),
      .s_st_enbl_i   (enable_translation_i),
      .g_st_enbl_i   (enable_g_translation_i),
      .v_i           (v_i),
      .update_i      (update_itlb),
      .lu_access_i   (itlb_lu_access),
      .lu_asid_i     (itlb_lu_asid),
      .lu_vmid_i     (vmid_i),
      .lu_vaddr_i    (fetch_areq_i.vaddr),
      .lu_gpaddr_o   (itlb_gpaddr),
      .lu_content_o  (itlb_content),
      .lu_g_content_o(itlb_g_content),
      .asid_to_be_flushed_i,
      .vmid_to_be_flushed_i,
      .vaddr_to_be_flushed_i,
      .gpaddr_to_be_flushed_i,
      .lu_is_page_o  (itlb_is_page),
      .lu_hit_o      (itlb_lu_hit)
  );

  cva6_tlb #(
      .CVA6Cfg          (CVA6Cfg),
      .pte_cva6_t       (pte_cva6_t),
      .tlb_update_cva6_t(tlb_update_cva6_t),
      .TLB_ENTRIES      (CVA6Cfg.DataTlbEntries),
      .HYP_EXT          (HYP_EXT)
  ) i_dtlb (
      .clk_i         (clk_i),
      .rst_ni        (rst_ni),
      .flush_i       (flush_tlb_i),
      .flush_vvma_i  (flush_tlb_vvma_i),
      .flush_gvma_i  (flush_tlb_gvma_i),
      .s_st_enbl_i   (en_ld_st_translation_i),
      .g_st_enbl_i   (en_ld_st_g_translation_i),
      .v_i           (ld_st_v_i),
      .update_i      (update_dtlb),
      .lu_access_i   (dtlb_lu_access),
      .lu_asid_i     (dtlb_lu_asid),
      .lu_vmid_i     (vmid_i),
      .lu_vaddr_i    (lsu_areq_i.vaddr),
      .lu_gpaddr_o   (dtlb_gpaddr),
      .lu_content_o  (dtlb_content),
      .lu_g_content_o(dtlb_g_content),
      .asid_to_be_flushed_i,
      .vmid_to_be_flushed_i,
      .vaddr_to_be_flushed_i,
      .gpaddr_to_be_flushed_i,
      .lu_is_page_o  (dtlb_is_page),
      .lu_hit_o      (dtlb_lu_hit)
  );


  cva6_shared_tlb #(
      .CVA6Cfg          (CVA6Cfg),
      .SHARED_TLB_WAYS  (2),
      .HYP_EXT          (HYP_EXT),
      .pte_cva6_t       (pte_cva6_t),
      .tlb_update_cva6_t(tlb_update_cva6_t)
  ) i_shared_tlb (
      .clk_i         (clk_i),
      .rst_ni        (rst_ni),
      .flush_i       (flush_tlb_i),
      .flush_vvma_i  (flush_tlb_vvma_i),
      .flush_gvma_i  (flush_tlb_gvma_i),
      .s_st_enbl_i   (enable_translation_i),
      .g_st_enbl_i   (enable_g_translation_i),
      .v_i           (v_i),
      .s_ld_st_enbl_i(en_ld_st_translation_i),
      .g_ld_st_enbl_i(en_ld_st_g_translation_i),
      .ld_st_v_i     (ld_st_v_i),

      .asid_to_be_flushed_i,
      .vaddr_to_be_flushed_i,
      .vmid_to_be_flushed_i,
      .gpaddr_to_be_flushed_i,
      .flush_busy_o(shared_tlb_flush_busy_o),

      .dtlb_asid_i  (dtlb_lu_asid),
      .itlb_asid_i  (itlb_lu_asid),
      .lu_vmid_i    (vmid_i),
      // from TLBs
      // did we miss?
      .itlb_access_i(itlb_lu_access),
      .itlb_hit_i   (itlb_lu_hit),
      .itlb_vaddr_i (fetch_areq_i.vaddr),

      .dtlb_access_i(dtlb_lu_access),
      .dtlb_hit_i   (dtlb_lu_hit),
      .dtlb_vaddr_i (lsu_areq_i.vaddr),

      // to TLBs, update logic
      .itlb_update_o(update_itlb),
      .dtlb_update_o(update_dtlb),

      // Performance counters
      .itlb_miss_o(itlb_miss_o),
      .dtlb_miss_o(dtlb_miss_o),
      .shared_tlb_miss_i(shared_tlb_miss),

      .shared_tlb_access_o(shared_tlb_access),
      .shared_tlb_hit_o   (shared_tlb_hit),
      .shared_tlb_vaddr_o (shared_tlb_vaddr),

      .itlb_req_o         (itlb_req),
      // to update shared tlb
      .shared_tlb_update_i(update_shared_tlb)
  );

  cva6_ptw #(
      .CVA6Cfg          (CVA6Cfg),
      .pte_cva6_t       (pte_cva6_t),
      .tlb_update_cva6_t(tlb_update_cva6_t),
      .ypb_mmu_ptw_req_t(ypb_mmu_ptw_req_t),
      .ypb_mmu_ptw_rsp_t(ypb_mmu_ptw_rsp_t),
      .HYP_EXT          (HYP_EXT)
  ) i_ptw (
      .clk_i                 (clk_i),
      .rst_ni                (rst_ni),
      .flush_i,
      .new_req_i             (new_ptw_req),
      .ptw_active_o          (ptw_active),
      .walking_instr_o       (walking_instr),
      .ptw_error_o           (ptw_error),
      .ptw_error_at_g_st_o   (ptw_error_at_g_st),
      .ptw_err_at_g_int_st_o (ptw_err_at_g_int_st),
      .ptw_access_exception_o(ptw_access_exception),
      .enable_translation_i,
      .enable_g_translation_i,
      .en_ld_st_translation_i,
      .en_ld_st_g_translation_i,
      .v_i,
      .ld_st_v_i,
      .hlvx_inst_i           (hlvx_inst_i),
      .priv_lvl_i,
      .ld_st_priv_lvl_i,
      .vs_sum_i,

      .lsu_is_store_i   (lsu_is_store_i),
      // PTW memory interface
      .ypb_mmu_ptw_req_o(ypb_mmu_ptw_req_o),
      .ypb_mmu_ptw_rsp_i(ypb_mmu_ptw_rsp_i),

      // to Shared TLB, update logic
      .shared_tlb_update_o(update_shared_tlb),

      .update_vaddr_o(update_vaddr),

      .asid_i,
      .vs_asid_i,
      .vmid_i,

      // from shared TLB
      // did we miss?
      .shared_tlb_access_i(shared_tlb_access),
      .shared_tlb_hit_i   (shared_tlb_hit),
      .shared_tlb_vaddr_i (shared_tlb_vaddr),

      .itlb_req_i(itlb_req),

      .satp_ppn_i,
      .vsatp_ppn_i,
      .hgatp_ppn_i,
      .mxr_i,
      .vmxr_i,
      .mbe_i(mbe_i),

      // Performance counters
      .shared_tlb_miss_o(shared_tlb_miss),  //open for now

      // PMP
      .pmpcfg_i   (pmpcfg_i),
      .pmpaddr_i  (pmpaddr_i),
      .bad_paddr_o(ptw_bad_paddr),
      .bad_gpaddr_o(ptw_bad_gpaddr),
      .aborted_req_o(aborted_ptw_req)
  );

  //-----------------------
  // Instruction Interface
  //-----------------------
  localparam int PPNWMin = (CVA6Cfg.PPNW - 1 > 29) ? 29 : CVA6Cfg.PPNW - 1;

  // The instruction interface is a simple request response interface
  always_comb begin : instr_interface
    final_fetch_ppn = '0;
    // MMU disabled: just pass through
    fetch_arsp_o.valid = fetch_areq_i.req;
    // The ITLB takes an entry at the end of this cycle: a fetch of its
    // address hits in the next cycle
    fetch_arsp_o.valid_next = update_itlb.valid;
    fetch_arsp_o.paddr  = CVA6Cfg.PLEN'(fetch_areq_i.vaddr[((CVA6Cfg.PLEN > CVA6Cfg.VLEN) ? CVA6Cfg.VLEN -1: CVA6Cfg.PLEN -1 ):0]);
    // two potential exception sources:
    // 1. HPTW threw an exception -> signal with a page fault exception
    // 2. We got an access error because of insufficient permissions -> throw an access exception
    fetch_arsp_o.exception = '0;
    // Check whether we are allowed to access this memory region from a fetch perspective.
    // The ITLB can be refilled from a shared TLB entry installed by a data access,
    // so the X bit has to be checked here as well.
    iaccess_err = fetch_areq_i.req && enable_translation_i &&  //
    (!itlb_content.x  //
    || ((priv_lvl_i == riscv::PRIV_LVL_U) && ~itlb_content.u)  //
    || ((priv_lvl_i == riscv::PRIV_LVL_S) && itlb_content.u));

    if (CVA6Cfg.RVH)
      i_g_st_access_err = fetch_areq_i.req && enable_g_translation_i &&
                          (!itlb_g_content.x || !itlb_g_content.u);
    // MMU enabled: address from TLB, request delayed until hit. Error when TLB
    // hit and no access right or TLB hit and translated address not valid (e.g.
    // AXI decode error), or when PTW performs walk due to ITLB miss and raises
    // an error.
    if ((enable_translation_i || enable_g_translation_i)) begin
      // If second-level address translation is enabled:
      // - in VS stage, check that all bits [CVA6Cfg.VLEN-1:CVA6Cfg.SV-1] are equal
      // - in pure G stage (SV39x4 mode), [CVA6Cfg.VLEN-1:CVA6Cfg.GPLEN] must be zero.
      // - in pure G stage (SV32x4 mode), no check is needed.
      if (fetch_areq_i.req && fetch_noncanonical) begin
        fetch_arsp_o.exception.cause = riscv::INSTR_PAGE_FAULT;
        fetch_arsp_o.exception.valid = 1'b1;
        if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(fetch_areq_i.vaddr);
        if (CVA6Cfg.RVH) begin
          fetch_arsp_o.exception.tval2 = '0;
          fetch_arsp_o.exception.tinst = '0;
          fetch_arsp_o.exception.gva   = v_i;
        end
      end else if (fetch_areq_i.req && enable_g_translation_i && !enable_translation_i && CVA6Cfg.IS_XLEN64 && ((fetch_areq_i.vaddr >> CVA6Cfg.GPLEN) != '0)) begin
        fetch_arsp_o.exception.cause = riscv::INSTR_GUEST_PAGE_FAULT;
        fetch_arsp_o.exception.valid = 1'b1;
        if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(fetch_areq_i.vaddr);
        if (CVA6Cfg.RVH) begin
          fetch_arsp_o.exception.tval2 = '0;
          fetch_arsp_o.exception.tinst = '0;
          fetch_arsp_o.exception.gva   = v_i;
        end
      end

      fetch_arsp_o.valid = 1'b0;

      final_fetch_ppn = (enable_g_translation_i && CVA6Cfg.RVH) ? itlb_g_content.ppn : itlb_content.ppn;
      fetch_arsp_o.paddr = {final_fetch_ppn, fetch_areq_i.vaddr[11:0]};

      if (CVA6Cfg.PtLevels == 3 && itlb_is_page[CVA6Cfg.PtLevels-2]) begin

        fetch_arsp_o.paddr[PPNWMin-(CVA6Cfg.VpnLen/CVA6Cfg.PtLevels):9+CVA6Cfg.PtLevels] = fetch_areq_i.vaddr[PPNWMin-(CVA6Cfg.VpnLen/CVA6Cfg.PtLevels):9+CVA6Cfg.PtLevels];

      end

      if (itlb_is_page[0]) begin

        fetch_arsp_o.paddr[PPNWMin:12] = fetch_areq_i.vaddr[PPNWMin:12];

      end
      if (fetch_areq_i.req && fetch_noncanonical) begin
        // A non-canonical fetch completes at once with the page fault set above
        fetch_arsp_o.valid = 1'b1;
      end else if (itlb_lu_hit) begin
        // ---------//
        // ITLB Hit
        // --------//
        // if we hit the ITLB output the request signal immediately
        fetch_arsp_o.valid = fetch_areq_i.req;
        // a VS-stage page fault comes before a G-stage fault
        if (CVA6Cfg.RVH && i_g_st_access_err && !iaccess_err) begin
          fetch_arsp_o.exception.cause = riscv::INSTR_GUEST_PAGE_FAULT;
          fetch_arsp_o.exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(fetch_areq_i.vaddr);
          if (CVA6Cfg.RVH) begin
            fetch_arsp_o.exception.tval2 = itlb_gpaddr[CVA6Cfg.GPLEN-1:0];
            fetch_arsp_o.exception.tinst = '0;
            fetch_arsp_o.exception.gva   = v_i;
          end

          // we got an access error
        end else if (iaccess_err) begin
          // throw a page fault
          fetch_arsp_o.exception.cause = riscv::INSTR_PAGE_FAULT;
          fetch_arsp_o.exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(fetch_areq_i.vaddr);
          if (CVA6Cfg.RVH) begin
            fetch_arsp_o.exception.tval2 = '0;
            fetch_arsp_o.exception.tinst = '0;
            fetch_arsp_o.exception.gva   = v_i;
          end
        end
      end else if (ptw_active && walking_instr && !new_fetch_req && !aborted_ptw_req) begin
        // ---------//
        // ITLB Miss
        // ---------//
        // watch out for exceptions happening during walking the page table
        fetch_arsp_o.valid = ptw_error | ptw_access_exception;
        if (ptw_error) begin
          if (CVA6Cfg.RVH && ptw_error_at_g_st) begin
            fetch_arsp_o.exception.cause = riscv::INSTR_GUEST_PAGE_FAULT;
            fetch_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(update_vaddr);
            if (CVA6Cfg.RVH) begin
              fetch_arsp_o.exception.tval2 = ptw_bad_gpaddr[CVA6Cfg.GPLEN-1:0];
              fetch_arsp_o.exception.tinst=(ptw_err_at_g_int_st ? (CVA6Cfg.IS_XLEN64 ? riscv::READ_64_PSEUDOINSTRUCTION : riscv::READ_32_PSEUDOINSTRUCTION) : '0);
              fetch_arsp_o.exception.gva = v_i;
            end
          end else begin
            fetch_arsp_o.exception.cause = riscv::INSTR_PAGE_FAULT;
            fetch_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn) fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(update_vaddr);
            if (CVA6Cfg.RVH) begin
              fetch_arsp_o.exception.tval2 = '0;
              fetch_arsp_o.exception.tinst = '0;
              fetch_arsp_o.exception.gva   = v_i;
            end
          end
        end else begin
          fetch_arsp_o.exception.cause = riscv::INSTR_ACCESS_FAULT;
          fetch_arsp_o.exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)  //To confirm this is the right TVAL 
            fetch_arsp_o.exception.tval = CVA6Cfg.XLEN'(update_vaddr);
          if (CVA6Cfg.RVH) begin
            fetch_arsp_o.exception.tval2 = '0;
            fetch_arsp_o.exception.tinst = '0;
            fetch_arsp_o.exception.gva   = v_i;
          end
        end
      end
    end
  end


  //-----------------------
  // Data Interface
  //-----------------------
  // Same request/response interface as the instruction interface: the
  // response belongs to the request presented in this cycle. It is valid on a
  // DTLB hit, when translation is off, on a misaligned exception, or when the
  // page table walk for this request ends with an error. The LSU stalls on
  // lsu_dtlb_hit_o: a misaligned access or a walk error with translation on
  // retires from the response it registered.
  always_comb begin : data_interface
    lsu_arsp_o.valid = lsu_areq_i.req;
    lsu_arsp_o.valid_next = 1'b0;  // Frontend only
    lsu_arsp_o.exception = misaligned_ex_i;

    // mute misaligned exceptions if there is no request otherwise they will throw accidental exceptions
    lsu_arsp_o.exception.valid = misaligned_ex_i.valid & lsu_areq_i.req;

    // we work with SV39 or SV32, so if VM is enabled, check that all bits [CVA6Cfg.VLEN-1:CVA6Cfg.SV-1] are equal to bit [CVA6Cfg.SV]
    canonical_addr_check = (lsu_areq_i.req && en_ld_st_translation_i &&
           !((&lsu_areq_i.vaddr[CVA6Cfg.VLEN-1:CVA6Cfg.SV-1]) == 1'b1 || (|lsu_areq_i.vaddr[CVA6Cfg.VLEN-1:CVA6Cfg.SV-1]) == 1'b0));

    // Check if the User flag is set, then we may only access it in supervisor mode
    // if SUM is enabled
    daccess_err = en_ld_st_translation_i &&
              ((ld_st_priv_lvl_i == riscv::PRIV_LVL_S && (ld_st_v_i ? !vs_sum_i : !sum_i ) && dtlb_content.u) || // SUM is not set and we are trying to access a user page in supervisor mode
    (ld_st_priv_lvl_i == riscv::PRIV_LVL_U && !dtlb_content.u));

    // The PTW checks R and MXR only on walks. The shared TLB refills the DTLB
    // without this check. MXR can also change after the fill. Therefore, check
    // R and MXR on DTLB hits.
    // HS-level MXR applies to both stages, vsstatus.MXR to the VS stage only.
    // HLVX, which needs X and not R, is left out.
    dload_perm_err = en_ld_st_translation_i && !(CVA6Cfg.RVH && hlvx_inst_i) &&
                     !(dtlb_content.r ||
                       (dtlb_content.x && (mxr_i || (CVA6Cfg.RVH && ld_st_v_i && vmxr_i))));

    hlvx_x_err = 1'b0;
    if (CVA6Cfg.RVH) begin
      csr_hs_ld_st_inst_o = hs_ld_st_inst_i;
      // The PTW path has its own permission checks while populating translation
      // state. Once a G-stage translation is cached and a later LSU access hits in
      // the DTLB, the hit path still has to re-check permissions against the
      // current access type. In particular, a prior HLVX hit must not cause a
      // later plain HLV load to inherit execute-only permission.
      g_load_exec_as_read_ok = dtlb_g_content.x && (mxr_i || hlvx_inst_i);
      g_load_access_ok = dtlb_g_content.r || g_load_exec_as_read_ok;
      d_g_st_access_err = en_ld_st_g_translation_i && (
                          !dtlb_g_content.u ||
                          !dtlb_g_content.a ||
                          (!lsu_is_store_i && !g_load_access_ok) ||
                          (hlvx_inst_i && !dtlb_g_content.x)
      );
      // HLVX needs execute permission at both stages, also on a DTLB hit
      hlvx_x_err = en_ld_st_translation_i && hlvx_inst_i && !dtlb_content.x;
    end

    lsu_arsp_o.paddr = (CVA6Cfg.PLEN)'(lsu_areq_i.vaddr[((CVA6Cfg.PLEN > CVA6Cfg.VLEN) ? CVA6Cfg.VLEN -1: CVA6Cfg.PLEN -1 ):0]);
    // The translated address depends only on the DTLB lookup, not on the
    // misaligned check: the load non-idempotent check reads it in s0. On a
    // misaligned access or a DTLB miss it is not used.
    if (en_ld_st_translation_i || en_ld_st_g_translation_i) begin
      lsu_arsp_o.paddr = {
        (en_ld_st_g_translation_i && CVA6Cfg.RVH) ? dtlb_g_content.ppn : dtlb_content.ppn,
        lsu_areq_i.vaddr[11:0]
      };

      if (CVA6Cfg.PtLevels == 3 && dtlb_is_page[CVA6Cfg.PtLevels-2]) begin
        lsu_arsp_o.paddr[PPNWMin-(CVA6Cfg.VpnLen/CVA6Cfg.PtLevels):9+CVA6Cfg.PtLevels] = lsu_areq_i.vaddr[PPNWMin-(CVA6Cfg.VpnLen/CVA6Cfg.PtLevels):9+CVA6Cfg.PtLevels];
      end

      if (dtlb_is_page[0]) begin
        lsu_arsp_o.paddr[PPNWMin:12] = lsu_areq_i.vaddr[PPNWMin:12];
      end
    end

    // translation is enabled and no misaligned exception occurred
    if ((en_ld_st_translation_i || en_ld_st_g_translation_i) && !misaligned_ex_i.valid) begin
      lsu_arsp_o.valid = 1'b0;

      // ---------
      // DTLB Hit
      // --------
      if (dtlb_lu_hit && lsu_areq_i.req) begin
        lsu_arsp_o.valid = 1'b1;
        // exception priority:
        // PAGE_FAULTS have higher priority than ACCESS_FAULTS
        // virtual memory based exceptions are PAGE_FAULTS
        // physical memory based exceptions are ACCESS_FAULTS (PMA/PMP)

        // this is a store
        if (lsu_is_store_i) begin
          // check if the page is write-able and we are not violating privileges
          // also check if the dirty flag is set
          if (CVA6Cfg.RVH && en_ld_st_g_translation_i &&
              !(en_ld_st_translation_i &&
                (!dtlb_content.w || daccess_err || canonical_addr_check || !dtlb_content.d)) &&
              (!dtlb_g_content.w || d_g_st_access_err || !dtlb_g_content.d)) begin
            lsu_arsp_o.exception.cause = riscv::STORE_GUEST_PAGE_FAULT;
            lsu_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn)
              lsu_arsp_o.exception.tval = {
                {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, lsu_areq_i.vaddr
              };
            if (CVA6Cfg.RVH) begin
              lsu_arsp_o.exception.tval2= CVA6Cfg.GPLEN'(dtlb_gpaddr[(CVA6Cfg.IS_XLEN32?CVA6Cfg.VLEN : CVA6Cfg.GPLEN)-1:0]);
              lsu_arsp_o.exception.tinst = '0;
              lsu_arsp_o.exception.gva = ld_st_v_i;
            end
          end else if ((en_ld_st_translation_i || !CVA6Cfg.RVH) && (!dtlb_content.w || daccess_err || canonical_addr_check || !dtlb_content.d)) begin
            lsu_arsp_o.exception.cause = riscv::STORE_PAGE_FAULT;
            lsu_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn)
              lsu_arsp_o.exception.tval = {
                {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, lsu_areq_i.vaddr
              };
            if (CVA6Cfg.RVH) begin
              lsu_arsp_o.exception.tval2 = '0;
              lsu_arsp_o.exception.tinst = lsu_tinst_i;
              lsu_arsp_o.exception.gva   = ld_st_v_i;
            end
          end
          // this is a load
        end else begin
          if (CVA6Cfg.RVH && !(daccess_err || dload_perm_err || canonical_addr_check || hlvx_x_err) &&
              d_g_st_access_err) begin
            lsu_arsp_o.exception.cause = riscv::LOAD_GUEST_PAGE_FAULT;
            lsu_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn)
              lsu_arsp_o.exception.tval = {
                {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, lsu_areq_i.vaddr
              };
            if (CVA6Cfg.RVH) begin
              lsu_arsp_o.exception.tval2= CVA6Cfg.GPLEN'(dtlb_gpaddr[(CVA6Cfg.IS_XLEN32?CVA6Cfg.VLEN : CVA6Cfg.GPLEN)-1:0]);
              lsu_arsp_o.exception.tinst = '0;
              lsu_arsp_o.exception.gva = ld_st_v_i;
            end
            // check for sufficient access privileges - throw a page fault if necessary
          end else if (daccess_err || dload_perm_err || canonical_addr_check || hlvx_x_err) begin
            lsu_arsp_o.exception.cause = riscv::LOAD_PAGE_FAULT;
            lsu_arsp_o.exception.valid = 1'b1;
            if (CVA6Cfg.TvalEn)
              lsu_arsp_o.exception.tval = {
                {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, lsu_areq_i.vaddr
              };
            if (CVA6Cfg.RVH) begin
              lsu_arsp_o.exception.tval2 = '0;
              lsu_arsp_o.exception.tinst = lsu_tinst_i;
              lsu_arsp_o.exception.gva   = ld_st_v_i;
            end
          end
        end
      end else

      // ---------
      // DTLB Miss
      // ---------
      // watch out for exceptions
      if (ptw_active && !walking_instr && lsu_areq_i.req && !new_lsu_req && !aborted_ptw_req) begin
        // page table walker threw an exception
        if (ptw_error) begin
          // an error makes the translation valid
          lsu_arsp_o.valid = 1'b1;
          // the page table walker can only throw page faults
          if (lsu_is_store_i) begin
            if (CVA6Cfg.RVH && ptw_error_at_g_st) begin
              lsu_arsp_o.exception.cause = riscv::STORE_GUEST_PAGE_FAULT;
              lsu_arsp_o.exception.valid = 1'b1;
              if (CVA6Cfg.TvalEn)
                lsu_arsp_o.exception.tval = {
                  {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, update_vaddr
                };
              if (CVA6Cfg.RVH) begin
                lsu_arsp_o.exception.tval2 = ptw_bad_gpaddr[CVA6Cfg.GPLEN-1:0];
                lsu_arsp_o.exception.tinst= (ptw_err_at_g_int_st ? (CVA6Cfg.IS_XLEN64 ? riscv::READ_64_PSEUDOINSTRUCTION : riscv::READ_32_PSEUDOINSTRUCTION) : '0);
                lsu_arsp_o.exception.gva = ld_st_v_i;
              end
            end else begin
              lsu_arsp_o.exception.cause = riscv::STORE_PAGE_FAULT;
              lsu_arsp_o.exception.valid = 1'b1;
              if (CVA6Cfg.TvalEn)
                lsu_arsp_o.exception.tval = {
                  {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, update_vaddr
                };
              if (CVA6Cfg.RVH) begin
                lsu_arsp_o.exception.tval2 = '0;
                lsu_arsp_o.exception.tinst = lsu_tinst_i;
                lsu_arsp_o.exception.gva   = ld_st_v_i;
              end
            end
          end else begin
            if (CVA6Cfg.RVH && ptw_error_at_g_st) begin
              lsu_arsp_o.exception.cause = riscv::LOAD_GUEST_PAGE_FAULT;
              lsu_arsp_o.exception.valid = 1'b1;
              if (CVA6Cfg.TvalEn)
                lsu_arsp_o.exception.tval = {
                  {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, update_vaddr
                };
              if (CVA6Cfg.RVH) begin
                lsu_arsp_o.exception.tval2 = ptw_bad_gpaddr[CVA6Cfg.GPLEN-1:0];
                lsu_arsp_o.exception.tinst= (ptw_err_at_g_int_st ? (CVA6Cfg.IS_XLEN64 ? riscv::READ_64_PSEUDOINSTRUCTION : riscv::READ_32_PSEUDOINSTRUCTION) : '0);
                lsu_arsp_o.exception.gva = ld_st_v_i;
              end
            end else begin
              lsu_arsp_o.exception.cause = riscv::LOAD_PAGE_FAULT;
              lsu_arsp_o.exception.valid = 1'b1;
              if (CVA6Cfg.TvalEn)
                lsu_arsp_o.exception.tval = {
                  {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, update_vaddr
                };
              if (CVA6Cfg.RVH) begin
                lsu_arsp_o.exception.tval2 = '0;
                lsu_arsp_o.exception.tinst = lsu_tinst_i;
                lsu_arsp_o.exception.gva   = ld_st_v_i;
              end
            end
          end
        end
        if (ptw_access_exception) begin
          // an error makes the translation valid
          lsu_arsp_o.valid = 1'b1;
          // Any fault of the page table walk should be based of the original access type
          lsu_arsp_o.exception.cause = lsu_is_store_i ? riscv::ST_ACCESS_FAULT : riscv::LD_ACCESS_FAULT;
          lsu_arsp_o.exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            lsu_arsp_o.exception.tval = {
              {CVA6Cfg.XLEN - CVA6Cfg.VLEN{lsu_areq_i.vaddr[CVA6Cfg.VLEN-1]}}, update_vaddr
            };
          if (CVA6Cfg.RVH) begin
            lsu_arsp_o.exception.tval2 = '0;
            lsu_arsp_o.exception.tinst = lsu_tinst_i;
            lsu_arsp_o.exception.gva   = ld_st_v_i;
          end
        end
      end
    end
  end

  // ----------
  // Registers
  // ----------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      shared_tlb_vaddr_prev <= '0;
      fetch_vaddr_prev      <= '0;
      lsu_vaddr_prev        <= '0;
    end else begin
      shared_tlb_vaddr_prev <= shared_tlb_vaddr;
      fetch_vaddr_prev      <= fetch_areq_i.vaddr;
      lsu_vaddr_prev        <= lsu_areq_i.vaddr;
    end
  end
endmodule
