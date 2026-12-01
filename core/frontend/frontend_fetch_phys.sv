// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Description: Physical fetch, one request phase
//
// Sends the fetch requests of frontend_pcgen on the YPB fetch port, in
// physical mode, and returns the fetch blocks, in order, to the realigner.
// The slave of the port answers the requests in their order. Only one
// useful fetch is in flight at a time.
//
// The fetch is physically addressed and takes one cycle: the request
// (preq) carries the physical address in the cycle of the translation, and
// the access check (pmp_fetch_check) is done in that cycle. A new fetch is
// issued in the cycle the data of the previous one arrives.
//
//   - A request stays presented until granted (YPB physical mode): a
//     refused request is held, its address in preq_paddr_q, and no new
//     fetch is issued.
//   - On a redirection the fetch in flight is given up on the YPB sideband
//     (flush_inflight, and flush_presented if it still waits for its grant),
//     which the slave may use or ignore, and the new fetch is sent in the
//     same cycle. The responses come in
//     order: the response of the given-up fetch is dropped when it arrives,
//     and at most one such response is pending.
//   - With an MMU, a fault is returned without data in the cycle the MMU
//     reports it, and waits in the MMU while the realigner cannot take it.
//     Without an MMU, the fetch block carries the PMP access fault. After a
//     fault no fetch is sent until a redirection.
//   - A fetch block the realigner cannot take is dropped and replayed one
//     cycle later, from a register: rsp_ready_i never reaches the fetch
//     address nor the YPB request.
// Details: design manual, "Frontend" chapter, section frontend_fetch_phys.

module frontend_fetch_phys
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type exception_t = logic,
    parameter type fetch_areq_t = logic,
    parameter type fetch_arsp_t = logic,
    parameter type ypb_fetch_req_t = logic,
    parameter type ypb_fetch_rsp_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,

    // Flushes
    // Redirect: discard every fetch in flight and issue none this cycle - CONTROLLER
    input logic flush_i,
    // Redirect: discard the last fetch issued only, the new address is
    // fetched this cycle. Also ends the fetch stream stopped by a returned
    // fault: the prediction comes from an instruction older than the
    // faulting one - BP
    input logic flush_last_i,
    // With flush_i: the address translation is flushed too, its pending
    // result will not come. Otherwise a flush lets the translation in
    // flight complete, and its result belongs to a discarded address - FRONTEND
    input logic translation_flushed_i,

    // Request, from and to the PC generation
    // Address fetched this cycle - PCGEN
    input logic [CVA6Cfg.VLEN-1:0] req_vaddr_i,
    // Do not issue a fetch this cycle - FRONTEND
    input logic req_hold_i,
    // The fetch of this cycle is issued, move to the next block - PCGEN
    output logic advance_o,
    // Redirect to fetch refetch_vaddr_o again: a fetch block was dropped
    // (replay) - PCGEN
    output logic refetch_o,
    output logic [CVA6Cfg.VLEN-1:0] refetch_vaddr_o,

    // Response, to the realigner
    // A fetch block of a fetch not discarded, or a fetch fault, is returned - FRONTEND
    output logic rsp_valid_o,
    // Address the fetch block was fetched from, or the faulting address - FRONTEND
    output logic [CVA6Cfg.VLEN-1:0] rsp_vaddr_o,
    // Fetch block, zero on a fault - FRONTEND
    output logic [CVA6Cfg.FETCH_WIDTH-1:0] rsp_data_o,
    // Address of the fetch in flight, from a register: the address of the
    // next fetch block returned - BP
    output logic [CVA6Cfg.VLEN-1:0] inflight_vaddr_o,
    // The response is a fault, or a fetch block with an access fault (PMP,
    // no MMU) - FRONTEND
    output logic rsp_ex_valid_o,
    // The exception of the response - FRONTEND
    output exception_t rsp_ex_o,
    // The realigner takes the response of this cycle. A fetch block not taken
    // is replayed, a fault not taken waits in the MMU - FRONTEND
    input logic rsp_ready_i,

    // Address translation and access check
    // Address translation response channel: the translation only, the
    // access check of the fetch is done here - EXECUTE
    input fetch_arsp_t arsp_i,
    // Address translation request channel - EXECUTE
    output fetch_areq_t areq_o,
    // Privilege level and virtualization mode of the fetch - CSR
    input riscv::priv_lvl_t priv_lvl_i,
    input logic v_i,
    // PMP configuration - CSR
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,

    // Instruction memory
    // YPB Fetch Request channel - CACHES
    output ypb_fetch_req_t ypb_fetch_req_o,
    // YPB Fetch Response channel - CACHES
    input  ypb_fetch_rsp_t ypb_fetch_rsp_i
);

  // ---------------
  // Access check of the fetch
  // ---------------

  // The translation response, with the access check of the fetch
  fetch_arsp_t arsp;

  // The exception of a fetch: a fault of the translation first, then the
  // access fault of its physical address. tval is not set here: the
  // exception returned takes it from the address of the fetch.
  function automatic exception_t add_access_fault(exception_t translation_ex, logic access_fault,
                                                  logic v);
    add_access_fault = translation_ex;
    if (!translation_ex.valid && access_fault) begin
      add_access_fault       = '0;
      add_access_fault.cause = riscv::INSTR_ACCESS_FAULT;
      add_access_fault.valid = 1'b1;
      if (CVA6Cfg.RVH) add_access_fault.gva = v;
    end
  endfunction

  // ---------------
  // State
  // ---------------

  // The useful fetch in flight. One at a time: the realigner expects the
  // fetch blocks in order.
  logic inflight_valid_q, inflight_valid_d;
  // Address of the fetch in flight, or of the last one issued
  logic [CVA6Cfg.VLEN-1:0] inflight_vaddr_q;
  // Without an MMU, the PMP verdict on its address, checked when it is
  // issued: when its data arrives, the PMP checks the next address
  logic inflight_access_fault_q;

  // The response of a fetch given up is still to come. The responses come
  // in order: it is the next response, the one after it answers the useful
  // fetch.
  logic dropped_pending_q, dropped_pending_d;

  // The translation in flight belongs to a discarded address: its result
  // is ignored until the MMU reports it. The interface carries no id, so
  // the first result reported is taken as that one.
  logic stale_translation_q;

  // A fault returned to the realigner ends the fetch stream until a
  // redirection: the faulting instruction traps, a misprediction older than
  // it discards it (flush_i), or a prediction older than it, still in the
  // realigner, redirects the fetch (flush_last_i).
  // While it is set nothing is requested, from the MMU either: the following
  // addresses are never executed, and translating them could walk the page
  // table.
  logic fault_sent_q, fault_sent_d;

  // The physical request waits for the grant of YPB: the address is held
  // in preq_paddr_q and no new fetch is issued
  typedef enum logic {
    PREQ_IDLE,
    PREQ_WAIT_GNT
  } preq_state_e;
  preq_state_e preq_state_d, preq_state_q;
  logic [CVA6Cfg.PLEN-1:0] preq_paddr_q;

  // The response of this cycle, if any, is a fault, from the translation
  logic rsp_is_fault;
  logic [CVA6Cfg.VLEN-1:0] fault_vaddr;

  // ---------------
  // Request
  // ---------------

  // A fetch is issued this cycle, and becomes the fetch in flight
  logic issue;
  // The address of this cycle is consumed, by a fetch issued or a fault
  // returned
  logic advance;
  // Every fetch in flight is discarded: flush of the controller or replay
  logic flush_all;
  // All the fetches in flight on a flush, the last one issued on a prediction
  logic flush_any;
  // The MMU reports a faulting translation for the address of this cycle
  logic translation_fault;
  // A fault is returned this cycle
  logic fault_rsp_valid;
  // The YPB fetch port returns the data of the fetch in flight
  logic ypb_rvalid;
  // The data of a fetch not discarded is returned. Built from registers,
  // the YPB response and flush_last_i only, so that the realigner can flush
  // on it.
  logic data_valid;
  // Physical address of the address of this cycle
  logic [CVA6Cfg.PLEN-1:0] req_paddr;

  // No fetch issued: the physical request waits for its grant, the
  // translation is not done, the slot of the fetch in flight is busy
  logic stall_preq, stall_translation, stall_inflight;

  logic req_access_fault;
  pmp_fetch_check #(
      .CVA6Cfg(CVA6Cfg)
  ) i_pmp_fetch_check (
      .check_i(arsp_i.fetch_valid),
      .paddr_i(arsp_i.fetch_paddr),
      .priv_lvl_i,
      .pmpcfg_i,
      .pmpaddr_i,
      .access_fault_o(req_access_fault)
  );
  always_comb begin
    arsp = arsp_i;
    arsp.fetch_exception = add_access_fault(arsp_i.fetch_exception, req_access_fault, v_i);
  end

  // ---------------
  // Replay
  // ---------------

  // A fetch block the realigner cannot take is dropped (rsp_dropped) and
  // fetched again one cycle later (replay): the redirection of the PC
  // generation and of the fetches in flight is registered, so that the
  // readiness of the realigner never reaches the fetch address. The fetch
  // issued in the cycle of the drop is discarded with the others by the
  // replay.
  // Not while a replay is pending: the blocks of that cycle are dropped.
  // replay_pending_q: a block was dropped in the previous cycle, its address
  // in replay_vaddr_q; replay: the replay is applied this cycle
  logic rsp_dropped, replay_pending_q, replay;
  logic [CVA6Cfg.VLEN-1:0] replay_vaddr_q;
  assign rsp_dropped = data_valid && !rsp_ready_i && !flush_i && !replay_pending_q;
  always_ff @(posedge clk_i or negedge rst_ni) begin : replay_ff
    if (!rst_ni) begin
      replay_pending_q <= 1'b0;
      replay_vaddr_q   <= '0;
    end else begin
      replay_pending_q <= rsp_dropped;
      if (rsp_dropped) replay_vaddr_q <= inflight_vaddr_q;
    end
  end
  // A flush of the next cycle supersedes the replay. So does a prediction:
  // it comes from instructions older than the dropped block, which is then
  // on the wrong path.
  assign replay = replay_pending_q && !flush_i && !flush_last_i;
  // The replay discards every fetch in flight: the responses are expected in
  // order, and those after the dropped one are on the path fetched again.
  assign flush_all = flush_i || replay;

  assign flush_any = flush_all || flush_last_i;
  assign translation_fault = CVA6Cfg.MmuPresent && arsp.fetch_exception.valid;
  assign ypb_rvalid = ypb_fetch_rsp_i.rvalid;
  assign data_valid = ypb_rvalid && !flush_last_i && !dropped_pending_q;
  // The response of this cycle answers the useful fetch in flight
  logic rsp_useful;
  assign rsp_useful = ypb_rvalid && !dropped_pending_q;
  assign req_paddr = CVA6Cfg.MmuPresent ? arsp.fetch_paddr : CVA6Cfg.PLEN'(req_vaddr_i);

  assign stall_preq = (preq_state_q == PREQ_WAIT_GNT);
  // With an MMU, a fetch is issued on a translation done without a fault
  assign stall_translation = CVA6Cfg.MmuPresent ? areq_o.fetch_req && (!arsp.fetch_valid || arsp.fetch_exception.valid) : 1'b0;
  // The useful fetch is given up this cycle without its response
  logic give_up_useful;
  assign give_up_useful = flush_any && inflight_valid_q && !rsp_useful;
  // The response of the fetch given up arrives: nothing is pending any more.
  // The useful fetch is given up without its response arriving this cycle:
  // its response is pending.
  always_comb begin : dropped_pending_comb
    dropped_pending_d = dropped_pending_q;
    if (ypb_rvalid && dropped_pending_q) dropped_pending_d = 1'b0;
    if (give_up_useful) dropped_pending_d = 1'b1;
  end
  // pragma translate_off
  // A second fetch is never given up while one is pending, unless the
  // pending response arrives in that cycle: stall_inflight rules it out
  dropped_pending_one :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      dropped_pending_q && give_up_useful |-> ypb_rvalid)
  else $fatal(1, "[frontend_fetch_phys] Fetch given up with a given-up response pending");
  // pragma translate_on
  // A new fetch is issued in the cycle the data of the previous one arrives.
  // A redirection gives the useful fetch up: the new one is issued in that
  // cycle.
  // A fetch is not issued while it could itself be given up with a given-up
  // response still pending, so that one at most is pending. A slave that
  // ignores the flush answers the fetch given up after its latency, before
  // any fetch issued later: such a slave serves the useful fetch no later
  // than if the fetch had waited for that response.
  assign stall_inflight = inflight_valid_q && !(rsp_useful && preq_state_q == PREQ_IDLE) &&
      !flush_any || dropped_pending_d;

  assign areq_o.fetch_vaddr = (req_vaddr_i >> CVA6Cfg.FETCH_ALIGN_BITS) << CVA6Cfg.FETCH_ALIGN_BITS;
  assign areq_o.fetch_req = !fault_sent_q;

  always_comb begin : issue_comb
    issue           = 1'b0;
    fault_rsp_valid = 1'b0;
    advance         = 1'b0;

    if (!CVA6Cfg.MmuPresent || ypb_fetch_rsp_i.vgnt) begin
      if (!(stall_preq || req_hold_i || stall_translation || fault_sent_q || stall_inflight)) begin
        issue   = !flush_all;
        advance = arsp.fetch_valid;
      end
    end
    // A faulting translation is returned in the cycle the MMU reports it.
    // The PC moves on only with the fault returned: a fault dropped by the
    // prediction of the cycle leaves the fetch address to be translated
    // again
    if (!data_valid && translation_fault && rsp_ready_i && !inflight_valid_q) begin
      fault_rsp_valid = arsp.fetch_valid && !flush_last_i && !stale_translation_q;
      advance         = fault_rsp_valid;
    end
  end

  assign advance_o = advance && (!stale_translation_q || !stall_translation);
  // The address is selected by a register
  assign refetch_o = replay;
  assign refetch_vaddr_o = replay_pending_q ? replay_vaddr_q : inflight_vaddr_q;

  // ---------------
  // Fetch in flight
  // ---------------

  always_comb begin : inflight_comb
    inflight_valid_d = inflight_valid_q;
    if (rsp_useful || flush_any) begin
      inflight_valid_d = 1'b0;
    end
    if (issue) begin
      inflight_valid_d = 1'b1;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : inflight_ff
    if (!rst_ni) begin
      inflight_valid_q        <= '0;
      inflight_vaddr_q        <= '0;
      inflight_access_fault_q <= '0;
    end else begin
      inflight_valid_q <= inflight_valid_d;
      if (issue) begin
        inflight_vaddr_q        <= req_vaddr_i;
        inflight_access_fault_q <= arsp.fetch_valid && arsp.fetch_exception.valid;
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : dropped_pending_ff
    if (!rst_ni) begin
      dropped_pending_q <= 1'b0;
    end else begin
      dropped_pending_q <= dropped_pending_d;
    end
  end

  // A fault is never held here: it is returned in the cycle the MMU reports
  // it, or waits in the MMU. A fault returned ends the fetch stream, a
  // redirection ends the sent fault.
  always_comb begin : fault_fsm
    fault_sent_d = fault_sent_q;
    if (flush_all || flush_last_i) begin
      fault_sent_d = 1'b0;
    end else if (fault_rsp_valid) begin
      fault_sent_d = 1'b1;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : translation_ff
    if (!rst_ni) begin
      stale_translation_q <= '0;
      fault_sent_q        <= 1'b0;
    end else begin
      fault_sent_q <= fault_sent_d;

      // Only a fault holds the fetch: the flag discards the first fault
      // reported, a successful translation passes and clears it
      if (arsp.fetch_valid) stale_translation_q <= 1'b0;
      else if ((flush_all && !translation_flushed_i) || flush_last_i) stale_translation_q <= 1'b1;
    end
  end

  // ---------------
  // YPB fetch port
  // ---------------

  // The attributes are those of the first byte of the aligned block: the
  // PMA regions are expected to be aligned to the fetch block, a block never
  // straddling two regions
  logic paddr_is_cacheable, paddr_is_bufferable;
  assign paddr_is_cacheable = config_pkg::is_inside_cacheable_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, ypb_fetch_req_o.paddr}
  );
  assign paddr_is_bufferable = config_pkg::is_inside_bufferable_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, ypb_fetch_req_o.paddr}
  );

  assign ypb_fetch_req_o.vreq = 1'b1;
  assign ypb_fetch_req_o.vaddr = req_vaddr_i;
  assign ypb_fetch_req_o.flush_inflight = flush_any && (inflight_valid_q || dropped_pending_q);
  // The request presented with the flush still waits for its grant: it may
  // not be withdrawn, and it is given up too. Otherwise the request
  // presented with the flush is the fetch of the new address.
  assign ypb_fetch_req_o.flush_presented = ypb_fetch_req_o.flush_inflight &&
                                          preq_state_q == PREQ_WAIT_GNT;
  assign ypb_fetch_req_o.paddr = {
    preq_state_q == PREQ_IDLE ? req_paddr[CVA6Cfg.PLEN-1:CVA6Cfg.FETCH_ALIGN_BITS] : preq_paddr_q[CVA6Cfg.PLEN-1:CVA6Cfg.FETCH_ALIGN_BITS],
    {CVA6Cfg.FETCH_ALIGN_BITS{1'b0}}
  };
  assign ypb_fetch_req_o.we = '0;
  assign ypb_fetch_req_o.be = '1;
  assign ypb_fetch_req_o.size = 2'(CVA6Cfg.FETCH_ALIGN_BITS);
  assign ypb_fetch_req_o.wdata = '0;
  assign ypb_fetch_req_o.aid = '0;
  assign ypb_fetch_req_o.atop = ariane_pkg::AMO_NONE;
  assign ypb_fetch_req_o.cbo_op = ariane_pkg::CBO_NONE;
  assign ypb_fetch_req_o.cacheable = paddr_is_cacheable;
  assign ypb_fetch_req_o.bufferable = paddr_is_bufferable;
  assign ypb_fetch_req_o.access_type = '0;  //  0 = fetch
  // The response is never held: a block the realigner cannot take is replayed
  assign ypb_fetch_req_o.rready = '1;

  always_comb begin : preq_fsm
    preq_state_d = preq_state_q;
    ypb_fetch_req_o.preq = 1'b0;

    // The physical request is held until its grant
    unique case (preq_state_q)
      PREQ_IDLE: begin
        if (issue) begin
          ypb_fetch_req_o.preq = 1'b1;
          if (!ypb_fetch_rsp_i.pgnt) begin
            preq_state_d = PREQ_WAIT_GNT;
          end
        end
      end

      PREQ_WAIT_GNT: begin
        ypb_fetch_req_o.preq = 1'b1;
        if (ypb_fetch_rsp_i.pgnt) begin
          preq_state_d = PREQ_IDLE;
        end
      end

      default: begin
        preq_state_d = PREQ_IDLE;
      end
    endcase
  end

  // Out of PREQ_WAIT_GNT, preq_paddr_q follows the address of the cycle, so
  // that it holds the one presented when the grant is refused
  always_ff @(posedge clk_i or negedge rst_ni) begin : preq_ff
    if (~rst_ni) begin
      preq_state_q <= PREQ_IDLE;
      preq_paddr_q <= '0;
    end else begin
      if (preq_state_q == PREQ_IDLE) begin
        preq_paddr_q <= req_paddr;
      end
      preq_state_q <= preq_state_d;
    end
  end

  // ---------------
  // Response
  // ---------------
  // rsp_ready_i, which depends on the prediction of this cycle, gates
  // rsp_valid_o only: the address, the data and the exception are selected
  // by rsp_is_fault. rsp_valid_o is never used here to fetch, advance, redirect
  // or flush, so that the readiness of the realigner stays off the fetch
  // address and the YPB request.
  //
  // A fault returned implies rsp_is_fault, and a fault wins over a fetch block
  // of the same cycle. A useful response requires a fetch in flight, which
  // rules out a faulting translation returned.
  //
  // A block or a fault arriving with a pending replay belongs to the path
  // fetched again: dropped too. Neither is masked by a flush: the realigner
  // takes it first.
  assign rsp_valid_o = (data_valid && !rsp_dropped || fault_rsp_valid) && !replay_pending_q;
  assign rsp_is_fault = translation_fault && !inflight_valid_q;
  assign rsp_vaddr_o = rsp_is_fault ? fault_vaddr : inflight_vaddr_q;
  assign inflight_vaddr_o = inflight_vaddr_q;
  assign rsp_data_o = rsp_is_fault ? '0 : ypb_fetch_rsp_i.rdata;
  // Without an MMU, the access fault comes with the fetch block
  assign rsp_ex_valid_o = rsp_is_fault || (!CVA6Cfg.MmuPresent && CVA6Cfg.NrPMPEntries != 0 &&
                                        inflight_access_fault_q);

  // pragma translate_off
  rsp_expected :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      ypb_rvalid |-> (inflight_valid_q || dropped_pending_q))
  else $fatal(1, "[frontend_fetch_phys] Fetch response with no fetch in flight");
  issue_one_useful :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      issue |-> (!inflight_valid_q || rsp_useful || flush_any))
  else $fatal(1, "[frontend_fetch_phys] Fetch issued with a useful one in flight");
  // Transactions granted and not answered yet, given up or not: one useful
  // one at most, and the given up ones bounded
  int unsigned outstanding;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) outstanding <= 0;
    else outstanding <= outstanding + (ypb_fetch_req_o.preq && ypb_fetch_rsp_i.pgnt) - ypb_rvalid;
  end
  outstanding_bounded :
  assert property (@(posedge clk_i) disable iff (!rst_ni) outstanding <= 2)
  else $fatal(1, "[frontend_fetch_phys] Fetches in flight beyond one useful and one given up");
  outstanding_matches :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      outstanding == int'(inflight_valid_q && preq_state_q == PREQ_IDLE) + int'(dropped_pending_q) ||
      preq_state_q == PREQ_WAIT_GNT)
  else
    $fatal(
        1, "[frontend_fetch_phys] Fetches in flight differ from the useful one and those given up"
    );
  // pragma translate_on

  // The MMU reports the translation of the address requested this cycle,
  // which the PC generation holds while the translation is pending
  assign fault_vaddr = req_vaddr_i;

  // The exception of the fault returned, reported in the cycle
  exception_t fault_ex;
  assign fault_ex = arsp.fetch_exception;

  // Only the three exceptions the frontend can raise are kept, decoded from
  // the configuration so that a cause that cannot occur costs no logic
  always_comb begin
    rsp_ex_o = '0;
    rsp_ex_o.valid = (CVA6Cfg.MmuPresent || CVA6Cfg.NrPMPEntries != 0);
    if (CVA6Cfg.MmuPresent && CVA6Cfg.RVH && fault_ex.cause == riscv::INSTR_GUEST_PAGE_FAULT) begin
      rsp_ex_o.cause = riscv::INSTR_GUEST_PAGE_FAULT;
    end else if (CVA6Cfg.NrPMPEntries != 0 && (CVA6Cfg.MmuPresent ?
        fault_ex.cause == riscv::INSTR_ACCESS_FAULT : 1'b1)) begin
      // Without an MMU, the only fetch exception is the access fault
      rsp_ex_o.cause = riscv::INSTR_ACCESS_FAULT;
    end else begin
      rsp_ex_o.cause = riscv::INSTR_PAGE_FAULT;
    end
    // tval is the address the fetch started from, not the aligned block
    if (CVA6Cfg.TvalEn)
      rsp_ex_o.tval = {
        {(CVA6Cfg.XLEN - CVA6Cfg.VLEN) {1'b0}}, CVA6Cfg.MmuPresent ? fault_vaddr : inflight_vaddr_q
      };
    if (CVA6Cfg.RVH) begin
      rsp_ex_o.tval2 = fault_ex.tval2;
      rsp_ex_o.tinst = fault_ex.tinst;
      rsp_ex_o.gva   = fault_ex.gva;
    end
  end

endmodule
