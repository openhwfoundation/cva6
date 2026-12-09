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
// Date: 22.05.2017
// Description: Store Unit, takes care of all store requests and atomic memory operations (AMOs)


module store_unit
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type ypb_store_req_t = logic,
    parameter type ypb_store_rsp_t = logic,
    parameter type ypb_amo_req_t = logic,
    parameter type ypb_amo_rsp_t = logic,
    parameter type exception_t = logic,
    parameter type lsu_ctrl_t = logic,
    parameter type mmu_arsp_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Flush - CONTROLLER
    input logic flush_i,
    // No store pending - COMMIT_STAGE
    output logic no_st_pending_o,
    // Store buffer is empty - LOAD_UNIT
    output logic store_buffer_empty_o,
    // Store instruction is valid - ISSUE_STAGE
    input logic valid_i,
    // Data input - ISSUE_STAGE
    input lsu_ctrl_t lsu_ctrl_i,
    // Pop store - LSU_BYPASS
    output logic pop_st_o,
    // Instruction commit - COMMIT_STAGE
    input logic commit_i,
    // Commit queue is ready to accept another commit request - COMMIT_STAGE
    output logic commit_ready_o,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    input logic amo_valid_commit_i,
    // Data Endian mode - CSR_REGFILE
    input logic mbe_i,
    // Store result is valid - ISSUE_STAGE
    output logic valid_o,
    // Transaction ID - ISSUE_STAGE
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id_o,
    // Store result - ISSUE_STAGE
    output logic [CVA6Cfg.XLEN-1:0] result_o,
    // Store exception output - ISSUE_STAGE
    output exception_t ex_o,
    // Address translation request - MMU/PMP
    output logic translation_req_o,
    // Virtual address - MMU/PMP
    output logic [CVA6Cfg.VLEN-1:0] vaddr_o,
    // Transformed trap instruction out - TO_BE_COMPLETED
    output logic [31:0] tinst_o,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    output logic hs_ld_st_inst_o,
    // TO_BE_COMPLETED - TO_BE_COMPLETED
    output logic hlvx_inst_o,
    // Translation of the request presented this cycle is valid - MMU
    input logic translation_valid_i,
    // Translation response after the PMP check: paddr and exception
    // (s1 with TwoPhaseReq, otherwise presented in same cycle s0)
    input mmu_arsp_t arsp_i,
    // Address to be checked - load_unit
    input logic [11:0] page_offset_i,
    // Address check result - load_unit
    output logic page_offset_matches_o,
    // Store cache response - DCACHE
    output ypb_store_req_t ypb_store_req_o,
    // Store cache request - DCACHE
    input ypb_store_rsp_t ypb_store_rsp_i,
    // AMO request - DCACHE
    output ypb_amo_req_t ypb_amo_req_o,
    // AMO response - DCACHE
    input ypb_amo_rsp_t ypb_amo_rsp_i,
    //Trigger module
    input logic sdtrig_store_stall_i,
    input logic [CVA6Cfg.XLEN-1:0] sdtrig_store_action_i
);

  // align data to address e.g.: shift data to be naturally 64
  function automatic [CVA6Cfg.XLEN-1:0] data_align(logic [2:0] addr, logic [63:0] data);
    // Set addr[2] to 1'b0 when 32bits
    logic [ 2:0] addr_tmp = {(addr[2] && CVA6Cfg.IS_XLEN64), addr[1:0]};
    logic [63:0] data_tmp = {64{1'b0}};
    case (addr_tmp)
      3'b000: data_tmp[CVA6Cfg.XLEN-1:0] = {data[CVA6Cfg.XLEN-1:0]};
      3'b001:
      data_tmp[CVA6Cfg.XLEN-1:0] = {data[CVA6Cfg.XLEN-9:0], data[CVA6Cfg.XLEN-1:CVA6Cfg.XLEN-8]};
      3'b010:
      data_tmp[CVA6Cfg.XLEN-1:0] = {data[CVA6Cfg.XLEN-17:0], data[CVA6Cfg.XLEN-1:CVA6Cfg.XLEN-16]};
      3'b011:
      data_tmp[CVA6Cfg.XLEN-1:0] = {data[CVA6Cfg.XLEN-25:0], data[CVA6Cfg.XLEN-1:CVA6Cfg.XLEN-24]};
      default:
      if (CVA6Cfg.IS_XLEN64) begin
        case (addr_tmp)
          3'b100:  data_tmp = {data[31:0], data[63:32]};
          3'b101:  data_tmp = {data[23:0], data[63:24]};
          3'b110:  data_tmp = {data[15:0], data[63:16]};
          3'b111:  data_tmp = {data[7:0], data[63:8]};
          default: data_tmp = {data[63:0]};
        endcase
      end
    endcase
    return data_tmp[CVA6Cfg.XLEN-1:0];
  endfunction

  // it doesn't matter what we are writing back as stores don't return anything
  assign result_o = lsu_ctrl_i.data;

  // directly forward exception fields (valid bit is set below)
  // A store trigger reports its own cause and the faulting address; otherwise
  // the exception carried in from the MMU passes through unchanged.
  assign ex_o.cause = (CVA6Cfg.SdtrigMcontrol6Store && sdtrig_store_stall_i && valid_i) ? sdtrig_store_action_i : arsp_i.exception.cause;
  assign ex_o.tval  = (CVA6Cfg.SdtrigMcontrol6Store && sdtrig_store_stall_i && valid_i) ? {{CVA6Cfg.XLEN - CVA6Cfg.VLEN{1'b0}}, lsu_ctrl_i.vaddr} : arsp_i.exception.tval;
  assign ex_o.tval2 = CVA6Cfg.RVH ? arsp_i.exception.tval2 : '0;
  assign ex_o.tinst = CVA6Cfg.RVH ? arsp_i.exception.tinst : '0;
  assign ex_o.gva = CVA6Cfg.RVH ? arsp_i.exception.gva : 1'b0;
  // Store triggers are precise: they break on the instruction itself, never
  // after it, so the deferred-exception bit stays clear here.
  assign ex_o.timing = 1'b0;

  // store buffer control signals
  logic instr_is_amo;

  // -------------
  // Byte-Swapper
  // -------------
  // The byte order of what is about to be stored is reversed when the
  // processor is in big endian data mode.
  logic [CVA6Cfg.XLEN-1:0] endian_data;
  always_comb begin
    endian_data = lsu_ctrl_i.data;
    if (CVA6Cfg.BigEndianEn && mbe_i) begin
      case (lsu_ctrl_i.operation)
        ariane_pkg::SB, ariane_pkg::HSV_B, ariane_pkg::FSB:
        endian_data[7:0] = {lsu_ctrl_i.data[7:0]};
        ariane_pkg::SH, ariane_pkg::HSV_H, ariane_pkg::FSH:
        endian_data[15:0] = {<<8{lsu_ctrl_i.data[15:0]}};
        ariane_pkg::SW, ariane_pkg::HSV_W, ariane_pkg::FSW, ariane_pkg::AMO_LRW, ariane_pkg::AMO_SCW,
        ariane_pkg::AMO_SWAPW, ariane_pkg::AMO_ADDW, ariane_pkg::AMO_ANDW, ariane_pkg::AMO_ORW,
        ariane_pkg::AMO_XORW, ariane_pkg::AMO_MAXW, ariane_pkg::AMO_MINW, ariane_pkg::AMO_MAXWU,
        ariane_pkg::AMO_MINWU:
        endian_data[31:0] = {<<8{lsu_ctrl_i.data[31:0]}};
        default: endian_data[CVA6Cfg.XLEN-1:0] = {<<8{lsu_ctrl_i.data[CVA6Cfg.XLEN-1:0]}};
      endcase
    end
  end
  assign instr_is_amo = is_amo(lsu_ctrl_i.operation);
  // keep the data and the byte enable for the second cycle (after address translation)
  logic [CVA6Cfg.XLEN-1:0] st_data, st_data_n, st_data_q;
  logic [(CVA6Cfg.XLEN/8)-1:0] st_be, st_be_n, st_be_q;
  logic [1:0] st_data_size, st_data_size_n, st_data_size_q;
  amo_t amo_op, amo_op_d, amo_op_q;
  fu_op cbo_op, cbo_op_d, cbo_op_q;

  logic store_buffer_valid, store_buffer_valid_d, store_buffer_valid_q;
  logic store_buffer_valid_no_flush, store_buffer_valid_no_flush_d, store_buffer_valid_no_flush_q;

  logic amo_buffer_valid, amo_buffer_valid_d, amo_buffer_valid_q;

  logic store_buffer_ready, amo_buffer_ready;

  logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id_n, trans_id_q;

  logic ex_s0, ex_s1;
  logic stall_translation;

  // output assignments
  assign vaddr_o = lsu_ctrl_i.vaddr;  // virtual address
  assign hs_ld_st_inst_o = CVA6Cfg.RVH ? lsu_ctrl_i.hs_ld_st_inst : 1'b0;
  assign hlvx_inst_o = CVA6Cfg.RVH ? lsu_ctrl_i.hlvx_inst : 1'b0;
  assign tinst_o = CVA6Cfg.RVH ? lsu_ctrl_i.tinst : '0;  // transformed instruction

  // As the Frontend, stall on the translation response itself: it is valid
  // with the request without an MMU, and on a DTLB hit, a misaligned access or
  // a page table walk error with one.
  assign stall_translation = translation_req_o && !translation_valid_i;

  // With TwoPhaseReq the store writes its buffer in s1, after the PMP check, and
  // arsp_i is the response of the previous cycle: a store that got a valid
  // response with an exception but could not be accepted then, and stalls now,
  // retires that exception here.
  assign ex_s0 = CVA6Cfg.TwoPhaseReq && stall_translation && arsp_i.exception.valid;
  assign ex_s1 = CVA6Cfg.TwoPhaseReq ? (store_buffer_valid_q || (CVA6Cfg.RVA && amo_buffer_valid_q)) && arsp_i.exception.valid : valid_i && arsp_i.exception.valid;

  always_comb begin : store_control
    // default assignment
    translation_req_o             = 1'b0;
    valid_o                       = 1'b0;
    amo_buffer_valid_d            = 1'b0;
    store_buffer_valid_d          = 1'b0;
    store_buffer_valid_no_flush_d = 1'b0;
    pop_st_o                      = 1'b0;
    ex_o.valid                    = 1'b0;
    trans_id_n                    = lsu_ctrl_i.trans_id;
    trans_id_o                    = lsu_ctrl_i.trans_id;

    // A store trigger matched: retire the instruction as an exception without
    // letting it reach the store buffer, so the write never happens.
    if (CVA6Cfg.SdtrigMcontrol6Store && sdtrig_store_stall_i && valid_i) begin
      pop_st_o          = 1'b0;
      valid_o           = 1'b1;
      translation_req_o = 1'b0;
      ex_o.valid        = 1'b1;
      trans_id_o        = lsu_ctrl_i.trans_id;
    end  // REQUEST
    else if (valid_i) begin
      translation_req_o = 1'b1;
      if (!stall_translation) begin
        if (CVA6Cfg.RVA && instr_is_amo) begin
          // With TwoPhaseReq, the AMO enters the 1-deep AMO buffer one cycle after
          // it is accepted (amo_buffer_valid_q): the buffer still reads empty
          // in that cycle, so a second AMO must wait for the push.
          if (amo_buffer_ready && !(CVA6Cfg.TwoPhaseReq && amo_buffer_valid_q)) begin
            pop_st_o = 1'b1;
            amo_buffer_valid_d = !flush_i;
            // RETIRE STORE IN S0 (no TwoPhaseReq)
            if (!CVA6Cfg.TwoPhaseReq) begin
              trans_id_o = lsu_ctrl_i.trans_id;
              valid_o    = 1'b1;
              ex_o.valid = ex_s1;
            end
          end
        end else begin
          if (store_buffer_ready) begin
            pop_st_o = 1'b1;
            store_buffer_valid_d = !flush_i;
            store_buffer_valid_no_flush_d = 1'b1;
            // RETIRE STORE IN S0 (no TwoPhaseReq)
            if (!CVA6Cfg.TwoPhaseReq) begin
              trans_id_o = lsu_ctrl_i.trans_id;
              valid_o    = 1'b1;
              ex_o.valid = ex_s1;
            end
          end
        end
      end
    end
    // RETIRE STORE IN S1 (TwoPhaseReq)
    if (CVA6Cfg.TwoPhaseReq) begin
      if (store_buffer_valid_q || (CVA6Cfg.RVA && amo_buffer_valid_q)) begin
        trans_id_o = trans_id_q;
        valid_o    = 1'b1;
        ex_o.valid = ex_s1;
      end else if (ex_s0) begin
        trans_id_o = lsu_ctrl_i.trans_id;
        valid_o    = 1'b1;
        ex_o.valid = 1'b1;
        pop_st_o = 1'b1;
      end
    end
  end

  // -----------
  // Re-aligner
  // -----------
  // re-align the write data to comply with the address offset
  always_comb begin
    st_be_n = lsu_ctrl_i.be;
    // don't shift the data if we are going to perform an AMO as we still need to operate on this data
    st_data_n = ((CVA6Cfg.RVA && instr_is_amo) ? endian_data[CVA6Cfg.XLEN-1:0] :
                 data_align(lsu_ctrl_i.vaddr[2:0], {{64 - CVA6Cfg.XLEN{1'b0}}, endian_data}));
    st_data_size_n = extract_transfer_size(lsu_ctrl_i.operation);
    // save AMO op for next cycle
    if (CVA6Cfg.RVA) begin
      case (lsu_ctrl_i.operation)
        AMO_LRW, AMO_LRD:     amo_op_d = AMO_LR;
        AMO_SCW, AMO_SCD:     amo_op_d = AMO_SC;
        AMO_SWAPW, AMO_SWAPD: amo_op_d = AMO_SWAP;
        AMO_ADDW, AMO_ADDD:   amo_op_d = AMO_ADD;
        AMO_ANDW, AMO_ANDD:   amo_op_d = AMO_AND;
        AMO_ORW, AMO_ORD:     amo_op_d = AMO_OR;
        AMO_XORW, AMO_XORD:   amo_op_d = AMO_XOR;
        AMO_MAXW, AMO_MAXD:   amo_op_d = AMO_MAX;
        AMO_MAXWU, AMO_MAXDU: amo_op_d = AMO_MAXU;
        AMO_MINW, AMO_MIND:   amo_op_d = AMO_MIN;
        AMO_MINWU, AMO_MINDU: amo_op_d = AMO_MINU;
        default:              amo_op_d = AMO_NONE;
      endcase
    end else begin
      amo_op_d = AMO_NONE;
    end

    if (CVA6Cfg.RVZiCbom) begin
      case (lsu_ctrl_i.operation)
        ariane_pkg::CBO_INVAL: cbo_op_d = ariane_pkg::CBO_INVAL;
        ariane_pkg::CBO_CLEAN: cbo_op_d = ariane_pkg::CBO_CLEAN;
        ariane_pkg::CBO_FLUSH: cbo_op_d = ariane_pkg::CBO_FLUSH;
        default:               cbo_op_d = ariane_pkg::CBO_NONE;
      endcase
    end else begin
      cbo_op_d = ariane_pkg::CBO_NONE;
    end
  end

  assign st_be = CVA6Cfg.TwoPhaseReq ? st_be_q : st_be_n;
  assign st_data = CVA6Cfg.TwoPhaseReq ? st_data_q : st_data_n;
  assign st_data_size = CVA6Cfg.TwoPhaseReq ? st_data_size_q : st_data_size_n;
  assign amo_op = CVA6Cfg.TwoPhaseReq ? amo_op_q : amo_op_d;
  assign cbo_op = CVA6Cfg.TwoPhaseReq ? cbo_op_q : cbo_op_d;
  assign store_buffer_valid = CVA6Cfg.TwoPhaseReq ? store_buffer_valid_q && !ex_s1 : store_buffer_valid_d;
  assign store_buffer_valid_no_flush = CVA6Cfg.TwoPhaseReq ? store_buffer_valid_no_flush_q && !ex_s1 : store_buffer_valid_no_flush_d;
  assign amo_buffer_valid = CVA6Cfg.TwoPhaseReq ? amo_buffer_valid_q && !ex_s1 : amo_buffer_valid_d;

  // ---------------
  // Store Queue
  // ---------------
  store_buffer #(
      .CVA6Cfg(CVA6Cfg),
      .ypb_store_req_t(ypb_store_req_t),
      .ypb_store_rsp_t(ypb_store_rsp_t)
  ) store_buffer_i (
      .clk_i,
      .rst_ni,
      .flush_i,
      .no_st_pending_o,
      .store_buffer_empty_o,
      .page_offset_i,
      .page_offset_matches_o,
      .commit_i,
      .commit_ready_o,
      .ready_o              (store_buffer_ready),
      .valid_i              (store_buffer_valid),
      // the flush signal can be critical and we need this valid
      // signal to check whether the page_offset matches or not,
      // functionally it doesn't make a difference whether we use
      // the correct valid signal or not as we are flushing
      // the whole pipeline anyway
      .valid_without_flush_i(store_buffer_valid_no_flush),
      .paddr_i              (arsp_i.paddr),
      .data_i               (st_data),
      .cbo_op_i             (cbo_op),
      .be_i                 (st_be),
      .data_size_i          (st_data_size),
      .ypb_store_req_o      (ypb_store_req_o),
      .ypb_store_rsp_i      (ypb_store_rsp_i)
  );

  if (CVA6Cfg.RVA) begin
    amo_buffer #(
        .CVA6Cfg(CVA6Cfg),
        .ypb_amo_req_t(ypb_amo_req_t),
        .ypb_amo_rsp_t(ypb_amo_rsp_t)
    ) i_amo_buffer (
        .clk_i,
        .rst_ni,
        .flush_i,
        .valid_i           (amo_buffer_valid),
        .ready_o           (amo_buffer_ready),
        .paddr_i           (arsp_i.paddr),
        .amo_op_i          (amo_op),
        .data_i            (st_data),
        .data_size_i       (st_data_size),
        .ypb_amo_req_o     (ypb_amo_req_o),
        .ypb_amo_rsp_i     (ypb_amo_rsp_i),
        .amo_valid_commit_i(amo_valid_commit_i),
        .no_st_pending_i   (no_st_pending_o)
    );
  end else begin
    assign amo_buffer_ready = '1;
    assign ypb_amo_req_o    = '0;
  end

  // ---------------
  // Registers
  // ---------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      st_be_q                       <= '0;
      st_data_q                     <= '0;
      st_data_size_q                <= '0;
      trans_id_q                    <= '0;
      amo_op_q                      <= AMO_NONE;
      cbo_op_q                      <= ariane_pkg::CBO_NONE;
      amo_buffer_valid_q            <= '0;
      store_buffer_valid_q          <= '0;
      store_buffer_valid_no_flush_q <= '0;
    end else begin
      st_be_q                       <= st_be_n;
      st_data_q                     <= st_data_n;
      trans_id_q                    <= trans_id_n;
      st_data_size_q                <= st_data_size_n;
      amo_op_q                      <= amo_op_d;
      cbo_op_q                      <= cbo_op_d;
      amo_buffer_valid_q            <= amo_buffer_valid_d;
      store_buffer_valid_q          <= store_buffer_valid_d;
      store_buffer_valid_no_flush_q <= store_buffer_valid_no_flush_d;
    end
  end

endmodule
