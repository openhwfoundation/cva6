// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Author: Florian Zaruba, ETH Zurich
// Date: 19.04.2017
// Description: Load Store Unit, handles address calculation and memory interface signals


module load_store_unit
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type ypb_store_req_t = logic,
    parameter type ypb_store_rsp_t = logic,
    parameter type ypb_amo_req_t = logic,
    parameter type ypb_amo_rsp_t = logic,
    parameter type ypb_load_req_t = logic,
    parameter type ypb_load_rsp_t = logic,
    parameter type ypb_mmu_ptw_req_t = logic,
    parameter type ypb_mmu_ptw_rsp_t = logic,
    parameter type exception_t = logic,
    parameter type fu_data_t = logic,
    parameter type mmu_areq_t = logic,
    parameter type mmu_arsp_t = logic,
    parameter type lsu_ctrl_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Flush - CONTROLLER
    input logic flush_i,
    // No store pending - COMMIT_STAGE
    output logic no_st_pending_o,
    // Shared TLB is busy processing a multi-cycle flush
    output logic shared_tlb_flush_busy_o,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic amo_valid_commit_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [31:0] tinst_i,
    // FU data needed to execute instruction - ISSUE_STAGE
    input fu_data_t fu_data_i,
    // Load Store Unit is ready - ISSUE_STAGE
    output logic lsu_ready_o,
    // Load Store Unit instruction is valid - ISSUE_STAGE
    input logic lsu_valid_i,

    // Load transaction ID - ISSUE_STAGE
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] load_trans_id_o,
    // Load result - ISSUE_STAGE
    output logic [CVA6Cfg.XLEN-1:0] load_result_o,
    // Load result is valid - ISSUE_STAGE
    output logic load_valid_o,
    // Load exception - ISSUE_STAGE
    output exception_t load_exception_o,

    // Store transaction ID - ISSUE_STAGE
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] store_trans_id_o,
    // Store result - ISSUE_STAGE
    output logic [CVA6Cfg.XLEN-1:0] store_result_o,
    // Store result is valid - ISSUE_STAGE
    output logic store_valid_o,
    // Store exception - ISSUE_STAGE
    output exception_t store_exception_o,

    // Commit the first pending store - COMMIT_STAGE
    input logic commit_i,
    // Commit queue is ready to accept another commit request - COMMIT_STAGE
    output logic commit_ready_o,
    // Commit transaction ID - COMMIT_STAGE
    input logic [CVA6Cfg.TRANS_ID_BITS-1:0] commit_tran_id_i,
    // The committing instruction is dropped (speculative scoreboard) - COMMIT_STAGE
    input logic commit_drop_i,

    // Enable virtual memory translation - CSR_REGFILE
    input logic enable_translation_i,
    // Enable G-Stage memory translation - CSR_REGFILE
    input logic enable_g_translation_i,
    // Enable virtual memory translation for load/stores - CSR_REGFILE
    input logic en_ld_st_translation_i,
    // Enable G-Stage memory translation for load/stores - CSR_REGFILE
    input logic en_ld_st_g_translation_i,

    // Instruction cache input request - FETCH
    input  mmu_areq_t fetch_areq_i,
    // Instruction cache output response - FETCH
    output mmu_arsp_t fetch_arsp_o,

    // Current privilege mode - CSR_REGFILE
    input riscv::priv_lvl_t priv_lvl_i,
    // Data Endian mode - CSR_REGFILE
    input logic mbe_i,
    // Current virtualization mode - CSR_REGFILE
    input logic v_i,
    // Privilege level at which load and stores should happen - CSR_REGFILE
    input riscv::priv_lvl_t ld_st_priv_lvl_i,
    // Virtualization mode at which load and stores should happen - CSR_REGFILE
    input logic ld_st_v_i,
    // Instruction is a hyp load/store - CSR_REGFILE
    output logic csr_hs_ld_st_inst_o,
    // Supervisor User Memory - CSR_REGFILE
    input logic sum_i,
    // Virtual Supervisor User Memory - CSR_REGFILE
    input logic vs_sum_i,
    // Make Executable Readable - CSR_REGFILE
    input logic mxr_i,
    // Make Executable Readable Virtual Supervisor - CSR_REGFILE
    input logic vmxr_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.PPNW-1:0] satp_ppn_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.PPNW-1:0] vsatp_ppn_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.ASID_WIDTH-1:0] vs_asid_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.PPNW-1:0] hgatp_ppn_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_to_be_flushed_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_to_be_flushed_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.VLEN-1:0] vaddr_to_be_flushed_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic [CVA6Cfg.GPLEN-1:0] gpaddr_to_be_flushed_i,
    // TLB flush - CONTROLLER
    input logic flush_tlb_i,
    input logic flush_tlb_vvma_i,
    input logic flush_tlb_gvma_i,
    // Instruction TLB miss - PERF_COUNTERS
    output logic itlb_miss_o,
    // Data TLB miss - PERF_COUNTERS
    output logic dtlb_miss_o,
    // Store cache response - DCACHE
    output ypb_store_req_t ypb_store_req_o,
    // Store cache request - DCACHE
    input ypb_store_rsp_t ypb_store_rsp_i,
    // AMO request - DCACHE
    output ypb_amo_req_t ypb_amo_req_o,
    // AMO response - DCACHE
    input ypb_amo_rsp_t ypb_amo_rsp_i,
    // AMO response, rdata as written to rd - COMMIT_STAGE
    output ypb_amo_rsp_t amo_rsp_o,
    // Load cache response - DCACHE
    output ypb_load_req_t ypb_load_req_o,
    // Load cache request - DCACHE
    input ypb_load_rsp_t ypb_load_rsp_i,
    // MMU PTW cache response - DCACHE
    output ypb_mmu_ptw_req_t ypb_mmu_ptw_req_o,
    // MMU PTW cache request - DCACHE
    input ypb_mmu_ptw_rsp_t ypb_mmu_ptw_rsp_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic dcache_wbuffer_empty_i,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic dcache_wbuffer_not_ni_i,
    // PMP configuration - CSR_REGFILE
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    // PMP address - CSR_REGFILE
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,

    // RVFI information - RVFI
    output lsu_ctrl_t                    rvfi_lsu_ctrl_o,
    // RVFI information - RVFI
    output logic      [CVA6Cfg.PLEN-1:0] rvfi_mem_paddr_o,
    //Trigger module communication
    input  logic                         sdtrig_load_cancel_i,
    input  logic      [CVA6Cfg.XLEN-1:0] sdtrig_load_action_i,
    output logic                         sdtrig_load_data_valid_o,
    output logic      [CVA6Cfg.XLEN-1:0] sdtrig_load_data_o,
    input  logic      [CVA6Cfg.XLEN-1:0] sdtrig_load_data_action_i,
    input  logic                         sdtrig_store_stall_i,
    input  logic      [CVA6Cfg.XLEN-1:0] sdtrig_store_action_i
);

  // data is misaligned
  logic                             data_misaligned;
  // --------------------------------------
  // 1st register stage - (stall registers)
  // --------------------------------------
  // those are the signals which are always correct
  // e.g.: they keep the value in the stall case
  lsu_ctrl_t                        lsu_ctrl;

  logic                             pop_st;
  logic                             pop_ld;

  // ------------------------------
  // Address Generation Unit (AGU)
  // ------------------------------
  // virtual address as calculated by the AGU in the first cycle
  logic      [    CVA6Cfg.VLEN-1:0] vaddr_i;
  logic      [    CVA6Cfg.XLEN-1:0] vaddr_xlen;
  logic                             overflow;
  logic                             g_overflow;
  logic      [(CVA6Cfg.XLEN/8)-1:0] be_i;

  assign vaddr_xlen = $unsigned($signed(fu_data_i.imm) + $signed(fu_data_i.operand_a));
  assign vaddr_i = vaddr_xlen[CVA6Cfg.VLEN-1:0];
  // we work with SV39 or SV32, so if VM is enabled, check that all bits [XLEN-1:38] or [XLEN-1:31] are equal
  assign overflow = (CVA6Cfg.IS_XLEN64 && (!((&vaddr_xlen[CVA6Cfg.XLEN-1:CVA6Cfg.SV-1]) == 1'b1 || (|vaddr_xlen[CVA6Cfg.XLEN-1:CVA6Cfg.SV-1]) == 1'b0)));
  if (CVA6Cfg.RVH) begin : gen_g_overflow_hyp
    assign g_overflow = (CVA6Cfg.IS_XLEN64 && (!((|vaddr_xlen[CVA6Cfg.XLEN-1:CVA6Cfg.SVX]) == 1'b0)));
  end else begin : gen_g_overflow_no_hyp
    assign g_overflow = 1'b0;
  end

  logic                                   st_valid_i;
  logic                                   ld_valid_i;
  logic                                   ld_translation_req;
  logic                                   st_translation_req;
  logic                                   mmu_is_store;
  logic                                   lsu_ctrl_is_lr;
  logic       [         CVA6Cfg.VLEN-1:0] ld_vaddr;
  logic       [                     31:0] ld_tinst;
  logic                                   ld_hs_ld_st_inst;
  logic                                   ld_hlvx_inst;
  logic       [         CVA6Cfg.VLEN-1:0] st_vaddr;
  logic       [                     31:0] st_tinst;
  logic                                   st_hs_ld_st_inst;
  logic                                   st_hlvx_inst;
  logic                                   translation_req;
  logic       [         CVA6Cfg.VLEN-1:0] mmu_vaddr;
  logic       [         CVA6Cfg.PLEN-1:0] fetch_vaddr_plen;
  logic                                   pmp_hs_ld_st_inst;
  logic       [                     31:0] mmu_tinst;
  logic                                   mmu_hs_ld_st_inst;
  logic                                   mmu_hlvx_inst;
  mmu_arsp_t                              pmp_fetch_arsp;
  logic                                   mmu_csr_hs_ld_st_inst;
  // Address translation of the load store unit, same interface as the
  // Frontend: the MMU response (lsu_arsp) is combinational, in the cycle of
  // the request.
  mmu_areq_t                              lsu_areq;
  mmu_arsp_t                              lsu_arsp;
  // DTLB hit of the request presented this cycle: the load and store units
  // stall until the DTLB hits. The PPN for the load non-idempotent check
  logic                                   dtlb_hit;
  logic       [         CVA6Cfg.PPNW-1:0] dtlb_ppn;
  // Exception of the translation response after the PMP check, to the load
  // and store units with its physical address ldst_paddr (s1 with
  // TwoPhaseReq, s0 without)
  logic       [         CVA6Cfg.PLEN-1:0] ldst_paddr;
  exception_t                             ldst_ex;

  logic                                   ld_valid;
  logic       [CVA6Cfg.TRANS_ID_BITS-1:0] ld_trans_id;
  logic       [         CVA6Cfg.XLEN-1:0] ld_result;
  logic                                   st_valid;
  logic       [CVA6Cfg.TRANS_ID_BITS-1:0] st_trans_id;
  logic       [         CVA6Cfg.XLEN-1:0] st_result;

  logic       [                     11:0] page_offset;
  logic                                   page_offset_matches;

  exception_t                             misaligned_exception;
  exception_t                             ld_ex;
  exception_t                             st_ex;

  logic                                   hs_ld_st_inst;
  logic                                   hlvx_inst;

  logic [1:0] sum, mxr;
  logic [CVA6Cfg.PPNW-1:0] satp_ppn[2:0];
  logic [CVA6Cfg.ASID_WIDTH-1:0] asid[2:0], asid_to_be_flushed[1:0];
  logic [CVA6Cfg.VLEN-1:0] vaddr_to_be_flushed[1:0];
  // -------------------
  // MMU e.g.: TLBs/PTW
  // -------------------

  if (CVA6Cfg.MmuPresent) begin : gen_mmu
    localparam HYP_EXT = CVA6Cfg.RVH ? 1 : 0;

    cva6_mmu #(
        .CVA6Cfg          (CVA6Cfg),
        .exception_t      (exception_t),
        .mmu_areq_t       (mmu_areq_t),
        .mmu_arsp_t       (mmu_arsp_t),
        .ypb_mmu_ptw_req_t(ypb_mmu_ptw_req_t),
        .ypb_mmu_ptw_rsp_t(ypb_mmu_ptw_rsp_t),
        .HYP_EXT          (HYP_EXT)
    ) i_cva6_mmu (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .flush_i(flush_i),
        .enable_translation_i(enable_translation_i),
        .enable_g_translation_i(enable_g_translation_i),
        .en_ld_st_translation_i(en_ld_st_translation_i),
        .en_ld_st_g_translation_i(en_ld_st_g_translation_i),
        .fetch_areq_i(fetch_areq_i),
        .fetch_arsp_o(pmp_fetch_arsp),
        // misaligned bypass
        .misaligned_ex_i(misaligned_exception),
        .lsu_areq_i(lsu_areq),
        .lsu_arsp_o(lsu_arsp),
        .lsu_dtlb_hit_o(dtlb_hit),  // same cycle as the request
        .lsu_tinst_i(mmu_tinst),
        .lsu_is_store_i(mmu_is_store),
        .csr_hs_ld_st_inst_o(mmu_csr_hs_ld_st_inst),

        .priv_lvl_i      (priv_lvl_i),
        .v_i,
        .ld_st_priv_lvl_i(ld_st_priv_lvl_i),
        .ld_st_v_i,
        .sum_i,
        .vs_sum_i,
        .mxr_i,
        .vmxr_i,
        .mbe_i           (mbe_i),

        .hlvx_inst_i    (mmu_hlvx_inst),
        .hs_ld_st_inst_i(mmu_hs_ld_st_inst),
        .satp_ppn_i,
        .vsatp_ppn_i,
        .hgatp_ppn_i,
        .asid_i,
        .vs_asid_i,
        .asid_to_be_flushed_i,
        .vmid_i,
        .vmid_to_be_flushed_i,
        .vaddr_to_be_flushed_i,
        .gpaddr_to_be_flushed_i,
        .flush_tlb_i,
        .flush_tlb_vvma_i,
        .flush_tlb_gvma_i,

        .itlb_miss_o(itlb_miss_o),
        .dtlb_miss_o(dtlb_miss_o),
        .shared_tlb_flush_busy_o(shared_tlb_flush_busy_o),

        .ypb_mmu_ptw_req_o(ypb_mmu_ptw_req_o),
        .ypb_mmu_ptw_rsp_i(ypb_mmu_ptw_rsp_i),

        .pmpcfg_i,
        .pmpaddr_i
    );
  end else begin : gen_no_mmu
    // fetch request without MMU, virtual and physical address are identical
    assign pmp_fetch_arsp.valid = fetch_areq_i.req;
    assign shared_tlb_flush_busy_o = 1'b0;  //default 0 for shared_tlb flush
    if (CVA6Cfg.VLEN >= CVA6Cfg.PLEN) begin : gen_virtual_physical_address_instruction_vlen_greater
      assign pmp_fetch_arsp.paddr = fetch_areq_i.vaddr[CVA6Cfg.PLEN-1:0];
    end else begin : gen_virtual_physical_address_instruction_plen_greater
      assign pmp_fetch_arsp.paddr = CVA6Cfg.PLEN'(fetch_areq_i.vaddr);
    end
    assign pmp_fetch_arsp.exception = 'h0;
    assign pmp_fetch_arsp.valid_next = 1'b0;

    // No page table walker: its YPB port is idle
    assign ypb_mmu_ptw_req_o = '0;
    assign itlb_miss_o = 1'b0;
    assign dtlb_miss_o = 1'b0;
    assign mmu_csr_hs_ld_st_inst = 1'b0;
    assign dtlb_hit = 1'b1;

    // Without an MMU the response is valid with the request, the physical
    // address is the virtual one and only a misaligned exception can fault it.
    assign lsu_arsp.valid = lsu_areq.req;
    assign lsu_arsp.valid_next = 1'b0;
    assign lsu_arsp.exception = misaligned_exception;
    if (CVA6Cfg.VLEN > CVA6Cfg.PLEN) begin : gen_paddr_vlen_greater
      assign lsu_arsp.paddr = lsu_areq.vaddr[CVA6Cfg.PLEN-1:0];
    end else begin : gen_paddr_plen_greater
      assign lsu_arsp.paddr = CVA6Cfg.PLEN'(lsu_areq.vaddr);
    end

  end

  assign lsu_areq.req = translation_req;
  assign lsu_areq.vaddr = mmu_vaddr;

  // PPN for the load non-idempotent check
  assign dtlb_ppn = lsu_arsp.paddr[CVA6Cfg.PLEN-1:12];

  // ------------------
  // Translation response to PMP
  // ------------------
  // The LSU keeps from the translation response only what the response to
  // the load and store units is built from (lsu_tr_t), and the PMP is a
  // checker with a 1-bit result. The cause and tval of an exception
  // are built after the PMP check, from the kept fields: the PMP result only
  // sets exception.valid (and gva with the hypervisor).
  //
  // With TwoPhaseReq the PMP checks the request in s1, the cycle after the
  // request: the LSU registers the kept fields, and the load and store units
  // read the PMP-checked response in s1. Without TwoPhaseReq the PMP checks
  // the request in the cycle it is presented (s0).

  // The exceptions the translation (misaligned check and MMU) can raise, each
  // with a load and a store cause
  typedef enum logic [1:0] {
    LSU_EX_ADDR_MISALIGNED,
    LSU_EX_ACCESS_FAULT,
    LSU_EX_PAGE_FAULT,
    LSU_EX_GUEST_PAGE_FAULT
  } lsu_ex_kind_e;

  // tval exists with TvalEn only, tval2, tinst and gva with the hypervisor
  // only: one bit tied to 0 otherwise
  localparam int unsigned TrVaddrBits = CVA6Cfg.TvalEn ? CVA6Cfg.VLEN : 1;
  localparam int unsigned TrTval2Bits = CVA6Cfg.RVH ? CVA6Cfg.GPLEN : 1;
  localparam int unsigned TrTinstBits = CVA6Cfg.RVH ? 32 : 1;

  typedef struct packed {
    // The translation is valid: the PMP checks its physical address
    logic                    valid;
    logic [CVA6Cfg.PLEN-1:0] paddr;
    // The access type of the PMP check
    logic                    is_store;
    logic                    hlvx_inst;
    // The translation raised an exception
    logic                    ex_valid;
    // Cause of the exception: of the translation with ex_valid, otherwise the
    // access fault of the PMP
    lsu_ex_kind_e            ex_kind;
    logic                    ex_store;
    // tval is the virtual address, sign-extended for an exception of the
    // MMU, zero-extended for the misaligned check and the PMP
    logic                    ex_tval_sext;
    logic [TrVaddrBits-1:0]  vaddr;
    logic [TrTval2Bits-1:0]  tval2;
    logic [TrTinstBits-1:0]  tinst;
    logic                    gva;
  } lsu_tr_t;

  // Kept fields of the translation of this cycle (s0), and of the
  // translation checked by the PMP (s1 with TwoPhaseReq, s0 without)
  lsu_tr_t lsu_tr, pmp_tr;

  always_comb begin : lsu_tr_kept
    lsu_tr           = '0;
    lsu_tr.valid     = lsu_arsp.valid;
    lsu_tr.paddr     = lsu_arsp.paddr;
    lsu_tr.is_store  = mmu_is_store;
    lsu_tr.hlvx_inst = CVA6Cfg.RVH && mmu_hlvx_inst;
    lsu_tr.ex_valid  = lsu_arsp.exception.valid;
    if (CVA6Cfg.TvalEn) lsu_tr.vaddr = TrVaddrBits'(mmu_vaddr);
    if (lsu_arsp.exception.valid) begin
      case (lsu_arsp.exception.cause)
        riscv::LD_ADDR_MISALIGNED, riscv::ST_ADDR_MISALIGNED: begin
          lsu_tr.ex_kind = LSU_EX_ADDR_MISALIGNED;
        end
        riscv::LD_ACCESS_FAULT, riscv::ST_ACCESS_FAULT: begin
          lsu_tr.ex_kind = LSU_EX_ACCESS_FAULT;
        end
        riscv::LOAD_GUEST_PAGE_FAULT, riscv::STORE_GUEST_PAGE_FAULT: begin
          lsu_tr.ex_kind = CVA6Cfg.RVH ? LSU_EX_GUEST_PAGE_FAULT : LSU_EX_PAGE_FAULT;
        end
        default: begin
          lsu_tr.ex_kind = LSU_EX_PAGE_FAULT;
        end
      endcase
      lsu_tr.ex_store = lsu_arsp.exception.cause inside {
        riscv::ST_ADDR_MISALIGNED,
        riscv::ST_ACCESS_FAULT,
        riscv::STORE_PAGE_FAULT,
        riscv::STORE_GUEST_PAGE_FAULT
      };
      // The MMU raises its exceptions only without a misaligned exception
      lsu_tr.ex_tval_sext = !misaligned_exception.valid;
      if (CVA6Cfg.RVH) begin
        lsu_tr.tval2 = TrTval2Bits'(lsu_arsp.exception.tval2);
        lsu_tr.tinst = TrTinstBits'(lsu_arsp.exception.tinst);
        lsu_tr.gva   = lsu_arsp.exception.gva;
      end
    end else begin
      lsu_tr.ex_kind  = LSU_EX_ACCESS_FAULT;
      lsu_tr.ex_store = mmu_is_store;
    end
  end

  if (CVA6Cfg.TwoPhaseReq) begin : gen_pmp_s1
    lsu_tr_t lsu_tr_q;
    logic lsu_hs_ld_st_inst_q;
    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (~rst_ni) begin
        lsu_tr_q            <= '0;
        lsu_hs_ld_st_inst_q <= 1'b0;
      end else begin
        lsu_tr_q            <= lsu_tr;
        lsu_hs_ld_st_inst_q <= mmu_hs_ld_st_inst;
      end
    end
    assign pmp_tr            = lsu_tr_q;
    assign pmp_hs_ld_st_inst = lsu_hs_ld_st_inst_q;
  end else begin : gen_pmp_s0
    assign pmp_tr            = lsu_tr;
    assign pmp_hs_ld_st_inst = 1'b0;
  end

  // The hypervisor load/store flag selects the privilege of the translation
  // (request presented, s0) and of the PMP check (s1 with TwoPhaseReq).
  assign csr_hs_ld_st_inst_o = mmu_csr_hs_ld_st_inst || (CVA6Cfg.RVH && pmp_hs_ld_st_inst);

  // ------------------
  // PMP
  // ------------------

  // The fetch gets the translation only: the frontend runs the PMP check
  // of the fetch (pmp_fetch_check) after its own translation register
  assign fetch_arsp_o = pmp_fetch_arsp;

  // The PMP checks a valid translation without exception: misaligned and
  // address translation exceptions have a higher priority.
  logic pmp_access_fault;
  pmp_data_if #(
      .CVA6Cfg(CVA6Cfg)
  ) i_pmp_data_if (
      .clk_i           (clk_i),
      .rst_ni          (rst_ni),
      .check_i         (pmp_tr.valid && !pmp_tr.ex_valid),
      .paddr_i         (pmp_tr.paddr),
      .is_store_i      (pmp_tr.is_store),
      .hlvx_inst_i     (pmp_tr.hlvx_inst),
      .ld_st_priv_lvl_i(ld_st_priv_lvl_i),
      .pmpcfg_i        (pmpcfg_i),
      .pmpaddr_i       (pmpaddr_i),
      .access_fault_o  (pmp_access_fault)
  );

  // Response to the load and store units. Only exception.valid and gva depend
  // on the PMP result, which ends a long path: cause and tval hold the access
  // fault of the PMP even when there is no exception, and are read only with
  // exception.valid.
  assign ldst_paddr = pmp_tr.paddr;

  always_comb begin : ldst_response
    ldst_ex       = '0;
    ldst_ex.valid = pmp_tr.ex_valid || pmp_access_fault;
    case (pmp_tr.ex_kind)
      LSU_EX_ADDR_MISALIGNED: begin
        ldst_ex.cause = pmp_tr.ex_store ? riscv::ST_ADDR_MISALIGNED : riscv::LD_ADDR_MISALIGNED;
      end
      LSU_EX_ACCESS_FAULT: begin
        ldst_ex.cause = pmp_tr.ex_store ? riscv::ST_ACCESS_FAULT : riscv::LD_ACCESS_FAULT;
      end
      LSU_EX_PAGE_FAULT: begin
        ldst_ex.cause = pmp_tr.ex_store ? riscv::STORE_PAGE_FAULT : riscv::LOAD_PAGE_FAULT;
      end
      default: begin
        ldst_ex.cause = pmp_tr.ex_store ? riscv::STORE_GUEST_PAGE_FAULT :
                                          riscv::LOAD_GUEST_PAGE_FAULT;
      end
    endcase
    if (CVA6Cfg.TvalEn) begin
      if (pmp_tr.ex_tval_sext) ldst_ex.tval = CVA6Cfg.XLEN'($signed(pmp_tr.vaddr));
      else ldst_ex.tval = CVA6Cfg.XLEN'(pmp_tr.vaddr);
    end
    if (CVA6Cfg.RVH) begin
      ldst_ex.tval2 = CVA6Cfg.GPLEN'(pmp_tr.tval2);
      ldst_ex.tinst = 32'(pmp_tr.tinst);
      ldst_ex.gva   = pmp_tr.gva || (pmp_access_fault && ld_st_v_i);
    end
  end

  logic store_buffer_empty;
  // ------------------
  // Store Unit
  // ------------------
  store_unit #(
      .CVA6Cfg(CVA6Cfg),
      .ypb_store_req_t(ypb_store_req_t),
      .ypb_store_rsp_t(ypb_store_rsp_t),
      .ypb_amo_req_t(ypb_amo_req_t),
      .ypb_amo_rsp_t(ypb_amo_rsp_t),
      .exception_t(exception_t),
      .lsu_ctrl_t(lsu_ctrl_t)
  ) i_store_unit (
      .clk_i,
      .rst_ni,
      .flush_i,
      .no_st_pending_o,
      .store_buffer_empty_o(store_buffer_empty),

      .valid_i   (st_valid_i),
      .lsu_ctrl_i(lsu_ctrl),
      .pop_st_o  (pop_st),
      .commit_i,
      .commit_ready_o,
      .amo_valid_commit_i,
      .mbe_i     (mbe_i),

      .valid_o              (st_valid),
      .trans_id_o           (st_trans_id),
      .result_o             (st_result),
      .ex_o                 (st_ex),
      // MMU port
      .translation_req_o    (st_translation_req),
      .vaddr_o              (st_vaddr),
      .tinst_o              (st_tinst),
      .hs_ld_st_inst_o      (st_hs_ld_st_inst),
      .hlvx_inst_o          (st_hlvx_inst),
      .paddr_i              (ldst_paddr),
      .ex_i                 (ldst_ex),
      .dtlb_hit_i           (dtlb_hit),
      // Load Unit
      .page_offset_i        (page_offset),
      .page_offset_matches_o(page_offset_matches),
      // to memory arbiter
      .ypb_amo_req_o        (ypb_amo_req_o),
      .ypb_amo_rsp_i        (ypb_amo_rsp_i),
      .amo_rsp_o            (amo_rsp_o),
      .ypb_store_req_o      (ypb_store_req_o),
      .ypb_store_rsp_i      (ypb_store_rsp_i),
      //Trigger module
      .sdtrig_store_stall_i (sdtrig_store_stall_i),
      .sdtrig_store_action_i(sdtrig_store_action_i)
  );

  // ------------------
  // Load Unit
  // ------------------
  load_unit #(
      .CVA6Cfg       (CVA6Cfg),
      .ypb_load_req_t(ypb_load_req_t),
      .ypb_load_rsp_t(ypb_load_rsp_t),
      .exception_t   (exception_t),
      .lsu_ctrl_t    (lsu_ctrl_t)
  ) i_load_unit (
      .clk_i,
      .rst_ni,
      .flush_i,
      .valid_i   (ld_valid_i),
      .lsu_ctrl_i(lsu_ctrl),
      .pop_ld_o  (pop_ld),

      .valid_o              (ld_valid),
      .trans_id_o           (ld_trans_id),
      .result_o             (ld_result),
      .ex_o                 (ld_ex),
      .mbe_i                (mbe_i),
      // MMU port
      .translation_req_o    (ld_translation_req),
      .vaddr_o              (ld_vaddr),
      .tinst_o              (ld_tinst),
      .hs_ld_st_inst_o      (ld_hs_ld_st_inst),
      .hlvx_inst_o          (ld_hlvx_inst),
      .paddr_i              (ldst_paddr),
      .ex_i                 (ldst_ex),
      .dtlb_hit_i           (dtlb_hit),
      .dtlb_ppn_i           (dtlb_ppn),
      // to store unit
      .page_offset_o        (page_offset),
      .page_offset_matches_i(page_offset_matches),
      .store_buffer_empty_i (store_buffer_empty),
      .commit_tran_id_i,
      .commit_drop_i,
      // to memory arbiter
      .ypb_load_req_o       (ypb_load_req_o),
      .ypb_load_rsp_i       (ypb_load_rsp_i),
      .dcache_wbuffer_not_ni_i,
      //sdtrig
      .sdtrig_load_cancel_i (sdtrig_load_cancel_i),
      .sdtrig_load_action_i (sdtrig_load_action_i)
  );

  // ----------------------------
  // Output Pipeline Register
  // ----------------------------

  // amount of pipeline registers inserted for load/store return path
  // can be tuned to trade-off IPC vs. cycle time

  exception_t load_exception;

  shift_reg #(
      .dtype(logic [$bits(ld_valid) + $bits(ld_trans_id) + $bits(ld_result) + $bits(ld_ex) - 1:0]),
      .Depth(CVA6Cfg.NrLoadPipeRegs)
  ) i_pipe_reg_load (
      .clk_i,
      .rst_ni,
      .d_i({ld_valid, ld_trans_id, ld_result, ld_ex}),
      .d_o({load_valid_o, load_trans_id_o, load_result_o, load_exception})
  );

  // Load data trigger: the result is compared as it leaves the output
  // register, with the load it belongs to, so the break and the load retire
  // together whatever NrLoadPipeRegs. It breaks after the load: the load
  // writes its result and the commit stage raises the break on the next
  // instruction (exception timing). A load that raised an exception has no
  // data to compare.
  assign sdtrig_load_data_valid_o = CVA6Cfg.SdtrigMcontrol6LoadData && load_valid_o && !load_exception.valid;
  assign sdtrig_load_data_o = load_result_o;
  always_comb begin
    load_exception_o = load_exception;
    if (sdtrig_load_data_valid_o && sdtrig_load_data_action_i != '0) begin
      load_exception_o.cause  = sdtrig_load_data_action_i;
      load_exception_o.timing = 1'b1;
    end
  end

  shift_reg #(
      .dtype(logic [$bits(st_valid) + $bits(st_trans_id) + $bits(st_result) + $bits(st_ex) - 1:0]),
      .Depth(CVA6Cfg.NrStorePipeRegs)
  ) i_pipe_reg_store (
      .clk_i,
      .rst_ni,
      .d_i({st_valid, st_trans_id, st_result, st_ex}),
      .d_o({store_valid_o, store_trans_id_o, store_result_o, store_exception_o})
  );

  // determine whether this is a load or store
  always_comb begin : which_op

    ld_valid_i        = 1'b0;
    st_valid_i        = 1'b0;

    translation_req   = 1'b0;
    mmu_vaddr         = {CVA6Cfg.VLEN{1'b0}};
    mmu_tinst         = {32{1'b0}};
    mmu_hs_ld_st_inst = 1'b0;
    mmu_hlvx_inst     = 1'b0;

    // check the operation to activate the right functional unit accordingly
    unique case (lsu_ctrl.fu)
      // all loads go here
      LOAD: begin
        ld_valid_i      = lsu_ctrl.valid;
        translation_req = ld_translation_req;
        mmu_vaddr       = ld_vaddr;
        if (CVA6Cfg.RVH) begin
          mmu_tinst         = ld_tinst;
          mmu_hs_ld_st_inst = ld_hs_ld_st_inst;
          mmu_hlvx_inst     = ld_hlvx_inst;
        end
      end
      // all stores go here
      STORE: begin
        st_valid_i      = lsu_ctrl.valid;
        translation_req = st_translation_req;
        mmu_vaddr       = st_vaddr;
        if (CVA6Cfg.RVH) begin
          mmu_tinst         = st_tinst;
          mmu_hs_ld_st_inst = st_hs_ld_st_inst;
          mmu_hlvx_inst     = st_hlvx_inst;
        end
      end
      // not relevant for the LSU
      default: ;
    endcase
  end

  // LR goes through the store unit but only reads memory: the MMU, PMP and
  // the exceptions detected here use the permissions and causes of a load.
  assign lsu_ctrl_is_lr = CVA6Cfg.RVA && (lsu_ctrl.operation inside {AMO_LRW, AMO_LRD});
  assign mmu_is_store   = st_translation_req && !lsu_ctrl_is_lr;

  // ------------------------
  // Hypervisor Load/Store
  // ------------------------
  // determine whether this is a hypervisor load or store
  if (CVA6Cfg.RVH) begin
    always_comb begin : hyp_ld_st
      // check the operator to activate the right functional unit accordingly
      hs_ld_st_inst = 1'b0;
      hlvx_inst     = 1'b0;
      case (lsu_ctrl.operation)
        // all loads go here
        HLV_B, HLV_BU, HLV_H, HLV_HU, HLV_W, HSV_B, HSV_H, HSV_W, HLV_WU, HLV_D, HSV_D: begin
          hs_ld_st_inst = 1'b1;
        end
        HLVX_WU, HLVX_HU: begin
          hs_ld_st_inst = 1'b1;
          hlvx_inst     = 1'b1;
        end
        default: ;
      endcase
    end
  end else begin
    assign hs_ld_st_inst = 1'b0;
    assign hlvx_inst     = 1'b0;
  end

  // ---------------
  // Byte Enable
  // ---------------
  // we can generate the byte enable from the virtual address since the last
  // 12 bit are the same anyway
  // and we can always generate the byte enable from the address at hand

  assign be_i = be_gen(
      vaddr_i[$clog2(CVA6Cfg.XLEN/8)-1:0], extract_transfer_size(fu_data_i.operation)
  );

  // ------------------------
  // Misaligned Exception
  // ------------------------
  // we can detect a misaligned exception immediately
  // the misaligned exception is passed to the functional unit via the MMU, which in case
  // can augment the exception if other memory related exceptions like a page fault or access errors
  always_comb begin : data_misaligned_detection
    misaligned_exception = '0;
    data_misaligned = 1'b0;

    if (lsu_ctrl.valid) begin
      if (CVA6Cfg.IS_XLEN64) begin
        case (lsu_ctrl.operation)
          // double word
          LD, SD, FLD, FSD,
                  AMO_LRD, AMO_SCD,
                  AMO_SWAPD, AMO_ADDD, AMO_ANDD, AMO_ORD,
                  AMO_XORD, AMO_MAXD, AMO_MAXDU, AMO_MIND,
                  AMO_MINDU, HLV_D, HSV_D: begin
            if (lsu_ctrl.vaddr[2:0] != 3'b000) begin
              data_misaligned = 1'b1;
            end
          end
          default: ;
        endcase
      end
      case (lsu_ctrl.operation)
        // word
        LW, LWU, SW, FLW, FSW,
                AMO_LRW, AMO_SCW,
                AMO_SWAPW, AMO_ADDW, AMO_ANDW, AMO_ORW,
                AMO_XORW, AMO_MAXW, AMO_MAXWU, AMO_MINW,
                AMO_MINWU, HLV_W, HLV_WU, HLVX_WU, HSV_W: begin
          if (lsu_ctrl.vaddr[1:0] != 2'b00) begin
            data_misaligned = 1'b1;
          end
        end
        // half word
        LH, LHU, SH, FLH, FSH, HLV_H, HLV_HU, HLVX_HU, HSV_H: begin
          if (lsu_ctrl.vaddr[0] != 1'b0) begin
            data_misaligned = 1'b1;
          end
        end
        // byte -> is always aligned
        default: ;
      endcase
    end

    if (data_misaligned) begin
      case (lsu_ctrl.fu)
        LOAD: begin
          misaligned_exception.cause = riscv::LD_ADDR_MISALIGNED;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        STORE: begin
          // LR is architecturally a load; a misaligned LR must raise
          // load-address-misaligned, not store-address-misaligned.
          misaligned_exception.cause = lsu_ctrl_is_lr ?
            riscv::LD_ADDR_MISALIGNED : riscv::ST_ADDR_MISALIGNED;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        default: ;
      endcase
    end

    if (CVA6Cfg.MmuPresent && en_ld_st_translation_i && lsu_ctrl.overflow) begin

      case (lsu_ctrl.fu)
        LOAD: begin
          misaligned_exception.cause = riscv::LOAD_PAGE_FAULT;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        STORE: begin
          misaligned_exception.cause = lsu_ctrl_is_lr ?
            riscv::LOAD_PAGE_FAULT : riscv::STORE_PAGE_FAULT;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        default: ;
      endcase
    end

    if (CVA6Cfg.MmuPresent && CVA6Cfg.RVH && en_ld_st_g_translation_i && !en_ld_st_translation_i && lsu_ctrl.g_overflow) begin

      case (lsu_ctrl.fu)
        LOAD: begin
          misaligned_exception.cause = riscv::LOAD_GUEST_PAGE_FAULT;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        STORE: begin
          misaligned_exception.cause = lsu_ctrl_is_lr ?
            riscv::LOAD_GUEST_PAGE_FAULT : riscv::STORE_GUEST_PAGE_FAULT;
          misaligned_exception.valid = 1'b1;
          if (CVA6Cfg.TvalEn)
            misaligned_exception.tval = {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl.vaddr};
          if (CVA6Cfg.RVH) begin
            misaligned_exception.tval2 = '0;
            misaligned_exception.tinst = lsu_ctrl.tinst;
            misaligned_exception.gva   = ld_st_v_i;
          end
        end
        default: ;
      endcase
    end
  end


  // ------------------
  // LSU Control
  // ------------------
  // new data arrives here
  lsu_ctrl_t lsu_req_i;

  assign lsu_req_i = {
    lsu_valid_i,
    vaddr_i,
    tinst_i,
    hs_ld_st_inst,
    hlvx_inst,
    overflow,
    g_overflow,
    fu_data_i.operand_b,
    be_i,
    fu_data_i.fu,
    fu_data_i.operation,
    fu_data_i.trans_id
  };

  lsu_bypass #(
      .CVA6Cfg(CVA6Cfg),
      .lsu_ctrl_t(lsu_ctrl_t)
  ) lsu_bypass_i (
      .clk_i,
      .rst_ni,
      .flush_i,
      .lsu_req_i      (lsu_req_i),
      .lsu_req_valid_i(lsu_valid_i),
      .pop_ld_i       (pop_ld),
      .pop_st_i       (pop_st),

      .lsu_ctrl_o(lsu_ctrl),
      .ready_o   (lsu_ready_o)
  );

  assign rvfi_lsu_ctrl_o  = lsu_ctrl;
  // Probe only: the translated address of the access currently presented to
  // the store buffer / AMO buffer. Pairing it with the access it belongs to is
  // done in cva6_rvfi.sv, no RVFI logic lives in the CPU RTL.
  assign rvfi_mem_paddr_o = ldst_paddr;

  //pragma translate_off
  // A load data trigger break goes with the load it matched, which leaves the
  // output register in the same cycle and carries it.
  sdtrig_load_data_on_its_load :
  assert property (@(posedge clk_i) disable iff (~rst_ni)
        (CVA6Cfg.SdtrigMcontrol6LoadData && sdtrig_load_data_action_i != '0)
        |-> (load_valid_o && !load_exception.valid && load_exception_o.timing))
  else $error("[load_store_unit] load data trigger break without the load it matched");
  //pragma translate_on

endmodule

