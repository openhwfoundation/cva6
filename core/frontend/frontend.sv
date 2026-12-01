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
// Contributors:
//   Florian Zaruba, ETH Zurich - Original Author
//   Yannick Casamatta, Thales - YPB protocol, split into blocks
//
// Description: Instruction fetch frontend
//
// Fetches the instructions from the YPB fetch port, splits them out of the
// fetch blocks, predicts the control flow and hands them to id_stage.
// Blocks, in pipeline order:
//   frontend_pcgen      address to fetch
//   frontend_fetch_vipt or frontend_fetch_phys
//                       address translation, access check, YPB fetch port:
//                       virtually indexed (P2P-VIPT), or physical with one
//                       request phase (FetchVipt)
//   instr_realign       up to NrInstrRealignPort instructions per cycle
//   instr_scan          pre-decode of the control flow instructions
//   frontend_predictor  BHT and BTB (frontend_bp_tables), RAS (frontend_bp);
//                       local, or common to the two cores of a DCLS
//   frontend_dispatch   instructions pushed into the instruction queue
//   instr_queue         buffer towards id_stage
//
// Redirections: flush_i (controller) empties every block. A prediction drops
// only the last fetch issued: the realigner keeps the instructions up to the
// predicted one. A refetch from the fetch interface sends the PC back to a
// fetch block refused by the full realigner (replay) or to a fetch that
// missed the ITLB (rewind).
//
// The BHT/BTB row of a fetch block is read while the block is in flight, off
// the prediction loop and the fetch request path, and is kept in the row
// store of the predictor when the realigner accepts the block. The row store
// relies on the realigner holding consecutive fetch blocks only and being
// emptied by every BTB update and predictor flush (assertions below).
//
// A fetch fault goes through the realigner as a fetch block without data.
// Only the oldest fetch exception is stored, here, and shared by the
// instructions flagged ex_valid. See the "Frontend" chapter of the design
// manual.

module frontend
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type exception_t = logic,
    parameter type branchpredict_sbe_t = logic,
    parameter type bp_resolve_t = logic,
    parameter type fetch_entry_t = logic,
    parameter type fetch_areq_t = logic,
    parameter type fetch_arsp_t = logic,
    parameter type ypb_fetch_req_t = logic,
    parameter type ypb_fetch_rsp_t = logic,
    parameter type bp_inputs_t = logic,
    parameter type bp_outputs_t = logic
) (
    // Clock and reset
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Next PC when reset - SUBSYSTEM
    input logic [CVA6Cfg.VLEN-1:0] boot_addr_i,

    // Flushes and redirections
    // Flush the branch predictors - CONTROLLER
    input logic flush_bp_i,
    // Flush requested by FENCE, mis-predict and exception - CONTROLLER
    input logic flush_i,
    // Halt requested by WFI - CONTROLLER
    input logic halt_i,
    // Halt frontend during fence.i, to avoid fetching a stale instruction - CONTROLLER
    input logic halt_frontend_i,
    // Set COMMIT PC as next PC requested by FENCE and CSR side-effect - CONTROLLER
    input logic set_pc_commit_i,
    // COMMIT PC - COMMIT
    input logic [CVA6Cfg.VLEN-1:0] pc_commit_i,
    // Exception event - COMMIT
    input logic ex_valid_i,
    // Return from exception event - CSR
    input logic eret_i,
    // Next PC when returning from exception - CSR
    input logic [CVA6Cfg.VLEN-1:0] epc_i,
    // Next PC when jumping into exception - CSR
    input logic [CVA6Cfg.VLEN-1:0] trap_vector_base_i,
    // Debug event - CSR
    input logic set_debug_pc_i,

    // Resolved control flow instructions
    // Mispredict event and next PC, update of the predictors - EXECUTE
    input bp_resolve_t resolved_branch_i,

    // CSR state of the fetch
    // Debug mode state - CSR
    input logic debug_mode_i,
    // Privilege level and virtualization mode of the fetch - CSR
    input riscv::priv_lvl_t priv_lvl_i,
    input logic v_i,
    // PMP configuration, for the access check of the fetch - CSR
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,

    // Address translation
    // Address translation response channel - EXECUTE
    input  fetch_arsp_t arsp_i,
    // Address translation request channel - EXECUTE
    output fetch_areq_t areq_o,

    // Instruction memory
    // YPB Fetch Request channel - CACHES
    output ypb_fetch_req_t ypb_fetch_req_o,
    // YPB Fetch Response channel - CACHES
    input  ypb_fetch_rsp_t ypb_fetch_rsp_i,

    // Fetch entries
    // Handshake's data between fetch and decode - ID_STAGE
    output fetch_entry_t [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_o,
    // Handshake's valid between fetch and decode - ID_STAGE
    output logic [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_valid_o,
    // Handshake's ready between fetch and decode - ID_STAGE
    input logic [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_ready_i,

    // DCLS
    // With DclsCommonBP: the outputs of the prediction common to the two
    // cores, and the inputs this core gives it (the main core drives it)
    input  bp_outputs_t dcls_common_bp_i,
    output bp_inputs_t  dcls_common_bp_o
);

  // -----------------------
  // Events, as the backend and the controller give them
  // -----------------------
  logic is_mispredict;
  assign is_mispredict = resolved_branch_i.valid & resolved_branch_i.is_mispredict;

  // -----------------------
  // Controls of each block, built from the events
  // -----------------------
  // The controller raises flush_i on every redirection from the backend
  // (misprediction, exception, xRET, fence, CSR side effect, debug): each
  // block drops what it holds for the wrong path.
  logic flush_realign, flush_dispatch, flush_queue;

  // flush_i comes with a misprediction too, in the same cycle: is_mispredict
  // only names the cause
  assign flush_realign  = flush_i | is_mispredict;
  assign flush_dispatch = flush_i | is_mispredict;
  assign flush_queue    = flush_i;

  // A prediction redirects the fetch: only the last fetch issued is on the
  // wrong path, those before it hold the predicted instruction
  logic flush_last_fetch;
  // A flush of the controller other than a misprediction comes with the
  // flush of the execute stage, which aborts the page table walk. A
  // misprediction, a replay or a prediction leaves the walk running.
  logic translation_flushed;
  // No fetch is issued while the instruction queue is full, nor during
  // fence.i: the memory side flushes of a fence.i, instruction and data,
  // are not simultaneous, and a fetch in between would bring back an
  // instruction the flush is meant to drop. The fetch is held before it is tracked as
  // in flight, since no response would come for it.
  logic hold_fetch;

  // -----------------------
  // Between blocks
  // -----------------------
  // PC generation <-> memory interface
  logic [CVA6Cfg.VLEN-1:0] fetch_vaddr;
  logic fetch_advance;
  // The fetch interface sends the PC generation back to an address: a
  // dropped fetch block (replay) or a fetch that missed the ITLB (rewind)
  logic refetch;
  logic [CVA6Cfg.VLEN-1:0] refetch_vaddr;

  // Response of the memory interface, into the realigner: a fetch block, or
  // a fetch fault, which goes through the realigner like a block of no data
  logic fetch_rsp_valid;
  logic [CVA6Cfg.VLEN-1:0] fetch_rsp_vaddr;
  // Address of the fetch in flight, whose BHT/BTB row is read
  logic [CVA6Cfg.VLEN-1:0] fetch_inflight_vaddr;
  logic [CVA6Cfg.FETCH_WIDTH-1:0] fetch_rsp_data;
  logic fetch_rsp_ex_valid;
  exception_t fetch_rsp_ex;

  // Realigner bus, one entry per realign port
  logic [CVA6Cfg.NrInstrRealignPort-1:0] realign_valid;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.MAX_INSTR_WIDTH-1:0] realign_instr;
  // entry NrInstrRealignPort is the address following the last instruction
  logic [CVA6Cfg.NrInstrRealignPort:0][CVA6Cfg.VLEN-1:0] realign_addr;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] realign_fragsize_m1;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] realign_ex_valid;
  logic realign_push_ready;
  logic realign_ex_pending;
  // The realigner accepts the fetch block of this cycle, as its slot write
  // does: a flush drops the block, a flush after the pop too unless the
  // block is the predicted target
  logic realign_push_accepted;

  // Prediction
  bp_inputs_t bp_inputs;
  bp_outputs_t bp_outputs;

  // Dispatch
  logic [CVA6Cfg.NrInstrRealignPort-1:0] queue_push;
  branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] dispatch_branch_predict;
  branchpredict_sbe_t [CVA6Cfg.NrInstrRealignPort-1:0] queue_branch_predict;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] realign_pop;
  logic realign_flush_after_pop;
  logic prediction_pending;
  // A fetch block can be pushed into the realigner. While a prediction is
  // pending, only the block of the cycle the realigner is emptied, the
  // predicted target, is taken: the realigner holds the instructions up to
  // the predicted one and nothing after them.
  logic fetch_rsp_ready;

  // Instruction queue
  logic [CVA6Cfg.NrInstrQueuePushPort-1:0] queue_push_ready;
  logic queue_target_full;
  logic queue_ex_pending;

  // Oldest fetch exception still referred to by a buffered instruction
  exception_t oldest_ex_d, oldest_ex_q;

  assign flush_last_fetch = bp_outputs.redirect;
  assign translation_flushed = flush_i && !resolved_branch_i.is_mispredict;
  assign hold_fetch = !(|queue_push_ready) || halt_frontend_i;

  // -----------------------
  // PC generation
  // -----------------------
  frontend_pcgen #(
      .CVA6Cfg(CVA6Cfg)
  ) i_frontend_pcgen (
      .clk_i,
      .rst_ni,
      .boot_addr_i,
      .redirect_predict_i   (bp_outputs.redirect),
      .predict_addr_i       (bp_outputs.predict_address),
      .redirect_refetch_i   (refetch),
      .refetch_vaddr_i      (refetch_vaddr),
      .redirect_mispredict_i(is_mispredict),
      .mispredict_addr_i    (resolved_branch_i.target_address),
      .redirect_eret_i      (eret_i),
      .epc_i,
      .redirect_trap_i      (ex_valid_i),
      .trap_vector_base_i,
      .redirect_commit_i    (set_pc_commit_i),
      .pc_commit_i,
      .commit_halted_i      (halt_i),
      .redirect_debug_i     (set_debug_pc_i),
      .advance_i            (fetch_advance),
      .fetch_vaddr_o        (fetch_vaddr)
  );

  // -----------------------
  // Memory interface
  // -----------------------
  // The fetch port takes either a virtual index then a physical tag
  // (frontend_fetch_vipt), or one physical request (frontend_fetch_phys)
  if (!CVA6Cfg.FetchVipt) begin : gen_fetch_phys
    frontend_fetch_phys #(
        .CVA6Cfg        (CVA6Cfg),
        .exception_t    (exception_t),
        .fetch_areq_t   (fetch_areq_t),
        .fetch_arsp_t   (fetch_arsp_t),
        .ypb_fetch_req_t(ypb_fetch_req_t),
        .ypb_fetch_rsp_t(ypb_fetch_rsp_t)
    ) i_frontend_fetch (
        .clk_i,
        .rst_ni,
        .flush_i,
        .flush_last_i         (flush_last_fetch),
        .translation_flushed_i(translation_flushed),
        .req_vaddr_i          (fetch_vaddr),
        .req_hold_i           (hold_fetch),
        .advance_o            (fetch_advance),
        .refetch_o            (refetch),
        .refetch_vaddr_o      (refetch_vaddr),
        .rsp_valid_o          (fetch_rsp_valid),
        .rsp_vaddr_o          (fetch_rsp_vaddr),
        .inflight_vaddr_o     (fetch_inflight_vaddr),
        .rsp_data_o           (fetch_rsp_data),
        .rsp_ex_valid_o       (fetch_rsp_ex_valid),
        .rsp_ex_o             (fetch_rsp_ex),
        .rsp_ready_i          (fetch_rsp_ready),
        .arsp_i,
        .areq_o,
        .priv_lvl_i,
        .v_i,
        .pmpcfg_i,
        .pmpaddr_i,
        .ypb_fetch_req_o,
        .ypb_fetch_rsp_i
    );
  end else begin : gen_fetch_vipt
    frontend_fetch_vipt #(
        .CVA6Cfg        (CVA6Cfg),
        .exception_t    (exception_t),
        .fetch_areq_t   (fetch_areq_t),
        .fetch_arsp_t   (fetch_arsp_t),
        .ypb_fetch_req_t(ypb_fetch_req_t),
        .ypb_fetch_rsp_t(ypb_fetch_rsp_t)
    ) i_frontend_fetch (
        .clk_i,
        .rst_ni,
        .flush_i,
        .flush_last_i         (flush_last_fetch),
        .translation_flushed_i(translation_flushed),
        .req_vaddr_i          (fetch_vaddr),
        .req_hold_i           (hold_fetch),
        .advance_o            (fetch_advance),
        .refetch_o            (refetch),
        .refetch_vaddr_o      (refetch_vaddr),
        .rsp_valid_o          (fetch_rsp_valid),
        .rsp_vaddr_o          (fetch_rsp_vaddr),
        .inflight_vaddr_o     (fetch_inflight_vaddr),
        .rsp_data_o           (fetch_rsp_data),
        .rsp_ex_valid_o       (fetch_rsp_ex_valid),
        .rsp_ex_o             (fetch_rsp_ex),
        .rsp_ready_i          (fetch_rsp_ready),
        .arsp_i,
        .areq_o,
        .priv_lvl_i,
        .v_i,
        .pmpcfg_i,
        .pmpaddr_i,
        .ypb_fetch_req_o,
        .ypb_fetch_rsp_i
    );
  end

  // -----------------------
  // Re-align instructions
  // -----------------------
  instr_realign #(
      .CVA6Cfg(CVA6Cfg)
  ) i_instr_realign (
      .clk_i,
      .rst_ni,
      .flush_i             (flush_realign),
      .push_i              (fetch_rsp_valid),
      .push_addr_i         (fetch_rsp_vaddr),
      .push_data_i         (fetch_rsp_data),
      .push_ex_valid_i     (fetch_rsp_ex_valid),
      .push_ready_o        (realign_push_ready),
      .pop_i               (realign_pop),
      .flush_after_pop_i   (realign_flush_after_pop),
      .prediction_pending_i(prediction_pending),
      .valid_o             (realign_valid),
      .ex_valid_o          (realign_ex_valid),
      .addr_o              (realign_addr),
      .fragsize_m1_o       (realign_fragsize_m1),
      .instr_o             (realign_instr),
      .ex_pending_o        (realign_ex_pending)
  );

  // -----------------------
  // Branch prediction: classification of the realigned instructions, then
  // prediction
  // -----------------------
  logic [CVA6Cfg.NrInstrRealignPort-1:0] scan_branch, scan_jump, scan_jalr, scan_return, scan_call;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] scan_imm;

  instr_scan #(
      .CVA6Cfg(CVA6Cfg)
  ) i_instr_scan (
      .instr_i      (realign_instr),
      .fragsize_m1_i(realign_fragsize_m1),
      .valid_i      (realign_valid),
      .is_branch_o  (scan_branch),
      .is_jump_o    (scan_jump),
      .is_return_o  (scan_return),
      .is_jalr_o    (scan_jalr),
      .is_call_o    (scan_call),
      .imm_o        (scan_imm)
  );

  // The inputs of the prediction
  assign bp_inputs = '{
          flush_predictors: flush_bp_i,
          debug_mode: debug_mode_i,
          resolved_branch: resolved_branch_i,
          valid: realign_valid,
          addr: realign_addr,
          is_branch: scan_branch,
          is_jump: scan_jump,
          is_jalr: scan_jalr,
          is_return: scan_return,
          is_call: scan_call,
          imm: scan_imm,
          committed: queue_push,
          hold_redirect: prediction_pending,
          flush: flush_dispatch,
          lookup_addr: fetch_inflight_vaddr,
          push_valid: realign_push_accepted,
          push_addr: fetch_rsp_vaddr
      };

  // With DclsCommonBP the predictor is the one common to the two cores of
  // the DCLS, outside of them; otherwise this core has its own
  if (CVA6Cfg.DclsEn && CVA6Cfg.DclsCommonBP) begin : gen_common_bp
    assign bp_outputs       = dcls_common_bp_i;
    assign dcls_common_bp_o = bp_inputs;
  end else begin : gen_local_bp
    frontend_predictor #(
        .CVA6Cfg            (CVA6Cfg),
        .branchpredict_sbe_t(branchpredict_sbe_t),
        .bp_resolve_t       (bp_resolve_t),
        .bp_inputs_t        (bp_inputs_t),
        .bp_outputs_t       (bp_outputs_t)
    ) i_frontend_predictor (
        .clk_i,
        .rst_ni,
        .bp_i(bp_inputs),
        .bp_o(bp_outputs)
    );
    assign dcls_common_bp_o = '0;
  end

  // -----------------------
  // Dispatch to the instruction queue
  // -----------------------
  frontend_dispatch #(
      .CVA6Cfg            (CVA6Cfg),
      .branchpredict_sbe_t(branchpredict_sbe_t)
  ) i_frontend_dispatch (
      .clk_i,
      .rst_ni,
      .flush_i                  (flush_dispatch),
      .realign_valid_i          (realign_valid),
      .branch_predict_i         (bp_outputs.branch_predict),
      .ras_operation_i          (bp_outputs.ras_operation),
      .ras_checkpoint_full_i    (bp_outputs.ras_checkpoint_full),
      .queue_push_ready_i       (queue_push_ready),
      .queue_target_full_i      (queue_target_full),
      .queue_push_o             (queue_push),
      .branch_predict_o         (dispatch_branch_predict),
      .realign_pop_o            (realign_pop),
      .realign_flush_after_pop_o(realign_flush_after_pop),
      .prediction_pending_o     (prediction_pending)
  );

  assign fetch_rsp_ready = prediction_pending ? realign_flush_after_pop : realign_push_ready;
  assign realign_push_accepted = fetch_rsp_valid && !flush_realign &&
                                 (!realign_flush_after_pop || prediction_pending);

  // The checkpoint is the one of the cycle the instruction is pushed, a kept
  // prediction included
  always_comb begin
    queue_branch_predict = dispatch_branch_predict;
    for (int unsigned i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin
      queue_branch_predict[i].ras_checkpoint_valid = bp_outputs.ras_checkpoint_valid[i];
      queue_branch_predict[i].ras_checkpoint_id    = bp_outputs.ras_checkpoint_id[i];
    end
  end

  // -----------------------
  // Oldest fetch exception
  // -----------------------
  // Only the oldest fetch exception is kept: the instruction it flags traps,
  // and the trap flushes the frontend. It is dropped once no buffered
  // instruction refers to it, e.g. when a prediction drops its block.
  logic ex_pending;
  assign ex_pending = realign_ex_pending || |(queue_push & realign_ex_valid) || queue_ex_pending;

  always_comb begin
    oldest_ex_d = oldest_ex_q;
    if (flush_i) begin
      oldest_ex_d = '0;
    end else if (!oldest_ex_q.valid || !ex_pending) begin
      oldest_ex_d = '0;
      if (fetch_rsp_valid && fetch_rsp_ex_valid) begin
        oldest_ex_d = fetch_rsp_ex;
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      oldest_ex_q <= '0;
    end else begin
      oldest_ex_q <= oldest_ex_d;
    end
  end

  // -----------------------
  // Instruction queue
  // -----------------------
  instr_queue #(
      .CVA6Cfg(CVA6Cfg),
      .exception_t(exception_t),
      .branchpredict_sbe_t(branchpredict_sbe_t),
      .fetch_entry_t(fetch_entry_t)
  ) i_instr_queue (
      .clk_i             (clk_i),
      .rst_ni            (rst_ni),
      .flush_i           (flush_queue),
      .push_i            (queue_push[CVA6Cfg.NrInstrQueuePushPort-1:0]),
      .push_ready_o      (queue_push_ready),
      .push_target_full_o(queue_target_full),
      .push_addr_i       (realign_addr[0]),
      .instr_i           (realign_instr[CVA6Cfg.NrInstrQueuePushPort-1:0]),
      .fragsize_m1_i     (realign_fragsize_m1[CVA6Cfg.NrInstrQueuePushPort-1:0]),
      .ex_valid_i        (realign_ex_valid[CVA6Cfg.NrInstrQueuePushPort-1:0]),
      .branch_predict_i  (queue_branch_predict[CVA6Cfg.NrInstrQueuePushPort-1:0]),
      .fetch_ex_i        (oldest_ex_q),
      .valid_o           (fetch_entry_valid_o),
      .ready_i           (fetch_entry_ready_i),
      .fetch_entry_o     (fetch_entry_o),
      .ex_pending_o      (queue_ex_pending)
  );

  // pragma translate_off
  push_within_push_ports :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      (queue_push >> CVA6Cfg.NrInstrQueuePushPort) == '0)
  else $error("[frontend] instruction pushed beyond the push ports of the queue");

  // Out of a flush, a fetch block returned is one the realigner has room
  // for: a refused block is dropped by the fetch interface and fetched
  // again, it reaches neither the realigner nor the row store of the
  // predictor
  push_is_ready :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      fetch_rsp_valid && !flush_realign |-> fetch_rsp_ready)
  else $error("[frontend] fetch block returned while the realigner refuses it");

  // A fetch block pushed is the fetch in flight, whose row the predictor
  // reads in the same cycle and stores with the block (a fault carries no
  // instruction to predict)
  push_is_lookup :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      fetch_rsp_valid && !fetch_rsp_ex_valid |-> fetch_rsp_vaddr == fetch_inflight_vaddr)
  else $error("[frontend] fetch block pushed is not the one whose row is read");

  // The BTB rows in the row store are not updated: a BTB update comes with
  // a misprediction, which empties the realigner
  btb_update_flushes_realign :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      resolved_branch_i.is_mispredict && resolved_branch_i.cf_type == ariane_pkg::JumpR
      |-> flush_realign)
  else $error("[frontend] BTB updated while the realigner keeps its blocks");

  // Nor are they reset: a flush of the predictors comes with a flush of the
  // realigner
  flush_bp_flushes_realign :
  assert property (@(posedge clk_i) disable iff (!rst_ni) flush_bp_i |-> flush_realign)
  else $error("[frontend] predictors flushed while the realigner keeps its blocks");
  // pragma translate_on

endmodule
