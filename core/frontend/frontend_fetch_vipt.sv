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
//
// Description: Memory interface of the frontend, through the instruction
// cache
//
// Sends the fetch requests on the YPB fetch port of the instruction cache, at
// the address given by the PC generation, and returns the fetch blocks in
// order. Only one useful fetch is in flight at a time.
//
// The fetch is virtually indexed, in two cycles:
//   cycle 1: the index (vreq, virtual address) is sent and the address is
//            translated. The PC generation moves to the next block without
//            waiting for the translation.
//   cycle 2: from the registered translation, the tag (preq) is sent, or
//            the request is aborted (flush_inflight). The PMA/PMP access
//            check is done in this cycle on the registered address. On an
//            ITLB miss the PC generation goes back to the address (rewind,
//            through refetch_o, no access made) and no fetch is sent until
//            the MMU reports its translation.
//   So the translation, the access check and the redirections are never on
//   the path from the PC generation to the cache, nor to the next PC. An
//   aborted fetch never answers: its slot is free in the cycle it is aborted.
//
// Response channel (rsp_*): one fetch block, or a fetch fault without data
// (page fault, or access fault found in the tag phase). After a fault no new
// fetch is sent until a redirection.
//
// Fetches dropped:
//   - flush_i (redirection of the controller): every fetch in flight.
//   - flush_last_i (prediction): the last fetch issued only.
//   - replay: a fetch block the consumer does not take (rsp_ready_i low)
//     cannot be held. It is dropped, and in the next cycle, from a register,
//     every fetch in flight is dropped and the PC generation is sent back to
//     the address of the block (refetch_o).
// A fault is held while rsp_ready_i is low instead, so that the page table
// is not walked again.

`include "utils_macros.svh"

module frontend_fetch_vipt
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
    // Redirect: discard every fetch in flight and issue none this cycle - CONTROLLER
    input logic flush_i,
    // Redirect: discard the last fetch issued only, the new address is fetched this cycle - BP
    input logic flush_last_i,
    // With flush_i, the address translation in flight is flushed too - FRONTEND
    input logic translation_flushed_i,
    // Address fetched this cycle - PCGEN
    input logic [CVA6Cfg.VLEN-1:0] req_vaddr_i,
    // Do not issue a fetch this cycle - FRONTEND
    input logic req_hold_i,
    // The fetch of this cycle is issued, move to the next block - PCGEN
    output logic advance_o,
    // Redirect to fetch refetch_vaddr_o again, after a replay or an ITLB miss (rewind) - PCGEN
    output logic refetch_o,
    // Address fetched again - PCGEN
    output logic [CVA6Cfg.VLEN-1:0] refetch_vaddr_o,
    // A fetch block of a fetch not discarded, or a fetch fault, is returned - FRONTEND
    output logic rsp_valid_o,
    // Address the fetch block was fetched from, or the faulting address - FRONTEND
    output logic [CVA6Cfg.VLEN-1:0] rsp_vaddr_o,
    // Fetch block, zero on a fault - FRONTEND
    output logic [CVA6Cfg.FETCH_WIDTH-1:0] rsp_data_o,
    // Address of the fetch in flight, the address of the next fetch block returned - BP
    output logic [CVA6Cfg.VLEN-1:0] inflight_vaddr_o,
    // The response is a fault - FRONTEND
    output logic rsp_ex_valid_o,
    // The exception of the response - FRONTEND
    output exception_t rsp_ex_o,
    // The realigner takes the response, a fetch block not taken is replayed - FRONTEND
    input logic rsp_ready_i,
    // Address translation response channel, the access check is done here - EXECUTE
    input fetch_arsp_t arsp_i,
    // Address translation request channel - EXECUTE
    output fetch_areq_t areq_o,
    // Privilege level of the fetch - CSR
    input riscv::priv_lvl_t priv_lvl_i,
    // Virtualization mode of the fetch - CSR
    input logic v_i,
    // PMP configuration - CSR
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    // PMP addresses - CSR
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,
    // Machine security configuration - CSR
    input riscv::mseccfg_t mseccfg_i,
    // YPB Fetch Request channel - CACHES
    output ypb_fetch_req_t ypb_fetch_req_o,
    // YPB Fetch Response channel - CACHES
    input ypb_fetch_rsp_t ypb_fetch_rsp_i
);

  // ---------------
  // Access check of the fetch
  // ---------------

  // The translation response
  fetch_arsp_t arsp;

  // A fetch exception as registered: only what rsp_ex_o is built from. tval
  // is taken from the address of the fetch and timing is left at 0, so
  // neither is kept. The cause is kept as the two comparisons rsp_ex_o
  // decodes, each tied to 0 in a configuration where it is not decoded.
  // tval2, tinst and gva exist with the hypervisor only, one bit tied to 0
  // otherwise. With an MMU an access fault occurs without PMP entries too:
  // the execute regions and the page table walk raise it.
  localparam bit DecodeGuestFault = CVA6Cfg.MmuPresent && CVA6Cfg.RVH;
  localparam bit DecodeAccessFault = CVA6Cfg.MmuPresent;
  // Without an MMU, fetch faults come from PMP entries or execute regions
  localparam bit FetchCheckFaults = CVA6Cfg.NrPMPEntries != 0 || CVA6Cfg.NrExecuteRegionRules != 0;
  localparam int unsigned Tval2Bits = CVA6Cfg.RVH ? CVA6Cfg.GPLEN : 1;
  localparam int unsigned TinstBits = CVA6Cfg.RVH ? 32 : 1;
  // A fetch block wider than 4 bytes hides address bits that htval keeps
  localparam bit Tval2FromStart = DecodeGuestFault && CVA6Cfg.FETCH_ALIGN_BITS > 2;
  typedef struct packed {
    logic valid;
    // The cause is INSTR_GUEST_PAGE_FAULT
    logic guest_page_fault;
    // The cause is INSTR_ACCESS_FAULT
    logic access_fault;
    logic [Tval2Bits-1:0] tval2;
    logic [TinstBits-1:0] tinst;
    logic gva;
  } fetch_fault_t;

  function automatic fetch_fault_t to_fetch_fault(exception_t ex);
    to_fetch_fault = '0;
    to_fetch_fault.valid = ex.valid;
    to_fetch_fault.guest_page_fault = DecodeGuestFault && ex.cause == riscv::INSTR_GUEST_PAGE_FAULT;
    to_fetch_fault.access_fault = DecodeAccessFault && ex.cause == riscv::INSTR_ACCESS_FAULT;
    if (CVA6Cfg.RVH) begin
      to_fetch_fault.tval2 = Tval2Bits'(ex.tval2);
      to_fetch_fault.tinst = TinstBits'(ex.tinst);
      to_fetch_fault.gva   = ex.gva;
    end
  endfunction

  // The exception returned for a fetch fault, tval aside. Only the three
  // causes the frontend can raise are kept; without an MMU the only fetch
  // exception is the access fault. valid is set by the configuration alone:
  // rsp_ex_valid_o tells whether the exception is raised.
  function automatic exception_t to_exception(fetch_fault_t fault);
    to_exception = '0;
    to_exception.valid = (CVA6Cfg.MmuPresent || FetchCheckFaults);
    if (fault.guest_page_fault) begin
      to_exception.cause = riscv::INSTR_GUEST_PAGE_FAULT;
    end else if (CVA6Cfg.MmuPresent ? fault.access_fault : FetchCheckFaults) begin
      to_exception.cause = riscv::INSTR_ACCESS_FAULT;
    end else begin
      to_exception.cause = riscv::INSTR_PAGE_FAULT;
    end
    if (CVA6Cfg.RVH) begin
      to_exception.tval2 = CVA6Cfg.GPLEN'(fault.tval2);
      to_exception.tinst = 32'(fault.tinst);
      to_exception.gva   = fault.gva;
    end
  endfunction

  // Exception of the fetch in its tag phase
  fetch_fault_t tag_ex;
  logic tag_fault;

  // The exception of a fetch: a fault of the translation first, then the
  // access fault of its physical address
  function automatic fetch_fault_t add_access_fault(fetch_fault_t translation_ex,
                                                    logic access_fault, logic v);
    add_access_fault = translation_ex;
    if (!translation_ex.valid && access_fault) begin
      add_access_fault              = '0;
      add_access_fault.access_fault = DecodeAccessFault;
      add_access_fault.valid        = 1'b1;
      if (CVA6Cfg.RVH) add_access_fault.gva = v;
    end
  endfunction

  // ---------------
  // State
  // ---------------

  // The useful fetch in flight. One at a time: the realigner expects the
  // fetch blocks in order, and the responses of the port carry no order
  // guarantee.
  logic inflight_valid_q, inflight_valid_d;
  // A redirection discarded it: its response is dropped
  logic inflight_discarded_q, inflight_discarded_d;
  // Address of the fetch in flight, or of the last one issued
  logic [CVA6Cfg.VLEN-1:0] inflight_vaddr_q;

  // The translation in flight belongs to a discarded address: its result
  // is ignored until the MMU reports it. The interface carries no id, so
  // the first result reported is taken as that one.
  logic stale_translation_q;

  // Fetch fault:
  //   FAULT_HELD: a fault of the tag phase waits for the realigner
  //     (rsp_ready_i), in held_fault_ex_q and held_fault_vaddr_q.
  //   FAULT_SENT: a fault returned to the realigner ends the fetch stream
  //     until a redirection: the faulting instruction traps, a
  //     misprediction older than it discards it (flush_i), or a prediction
  //     older than it, still in the realigner, redirects the fetch
  //     (flush_last_i).
  // In both states nothing is requested, from the MMU either: the
  // following addresses are never executed, and translating them could walk
  // the page table.
  typedef enum logic [1:0] {
    FAULT_NONE,
    FAULT_HELD,
    FAULT_SENT
  } fault_state_e;
  fault_state_e fault_state_d, fault_state_q;

  // Virtually indexed fetch in its tag phase: issued in the previous cycle,
  // with the translation of that cycle, registered. The PC generation moved
  // on without waiting for it.
  //   TAG_NONE:  no fetch in its tag phase.
  //   TAG_STALE: a redirection discarded it when it was issued.
  //   TAG_MISS:  its translation was not done (ITLB miss).
  //   TAG_HIT:   its translation was done (ITLB hit, or a fault), with its
  //              exception in tag_translation_ex_q.
  typedef enum logic [1:0] {
    TAG_NONE,
    TAG_STALE,
    TAG_MISS,
    TAG_HIT
  } tag_state_e;
  tag_state_e tag_state_d, tag_state_q;
  fetch_fault_t tag_translation_ex_q;
  logic [CVA6Cfg.PLEN-1:0] tag_paddr_q;
  // The tag phase is aborted: abort_slot for the reasons known from
  // registers and redirections, which free the slot for a new fetch in the
  // same cycle; abort_tag adds the access check of the tag phase.
  logic abort_slot, abort_tag;
  // With an MMU: the fetch in its tag phase missed the ITLB. The PC
  // generation goes back to its address and nothing is fetched until the
  // MMU fills the ITLB. It tells it one cycle ahead (fetch_valid_next): the
  // fetch of the address then hits. A walk ending with a fault fills
  // nothing: the fault is registered and returned in the next cycle, as a
  // fault of the tag phase, so that the fault response stays off the path
  // to the next PC.
  //   ITLB_NONE:         no wait.
  //   ITLB_WALK:         the address is presented to the MMU until its
  //                      translation is reported.
  //   ITLB_FILLED:       the ITLB was filled in the previous cycle, or the
  //                      address hit it without a fault: the fetch of the
  //                      address hits, the wait ends.
  //   ITLB_FAULT:        the translation of the address faulted in the
  //                      previous cycle, its exception in itlb_ex_q: the
  //                      fault is returned, the wait ends.
  //   ITLB_FILLED_FAULT: both in the same cycle. A walk reports its fill
  //                      and its fault in different states of the PTW, but
  //                      fetch_valid_next reports any fill of the ITLB, a
  //                      hit of the shared TLB included, and a fault may
  //                      come from an ITLB hit. The wait ends as on a fill
  //                      and the fault is returned, ending the fetch stream.
  // One bit per condition: waiting [2], filled [1], faulted [0].
  typedef enum logic [2:0] {
    ITLB_NONE         = 3'b000,
    ITLB_WALK         = 3'b100,
    ITLB_FILLED       = 3'b110,
    ITLB_FAULT        = 3'b101,
    ITLB_FILLED_FAULT = 3'b111
  } itlb_state_e;
  itlb_state_e itlb_state_d, itlb_state_q;
  logic rewind;
  fetch_fault_t itlb_ex_q;
  // Decode of itlb_state_q: the address waits for the ITLB, the ITLB was
  // filled, the translation faulted; itlb_fault_valid: that fault is
  // returned this cycle
  logic itlb_waiting, itlb_filled, itlb_faulted, itlb_fault_valid;
  // An index presented without its grant stays presented until granted:
  // the slave may keep the grant of an index it could not take and take
  // that index in a later cycle whatever vreq is then. Granted that way
  // after a redirection, it is aborted in its tag phase.
  //   VREQ_NONE:       no index held.
  //   VREQ_HELD:       an index was refused its grant, it stays presented.
  //   VREQ_HELD_STALE: same, and a redirection made its address stale.
  // One bit per condition: stale [1], held [0].
  typedef enum logic [1:0] {
    VREQ_NONE       = 2'b00,
    VREQ_HELD       = 2'b01,
    VREQ_HELD_STALE = 2'b11
  } vreq_state_e;
  vreq_state_e vreq_state_d, vreq_state_q;
  logic vreq, vreq_held, vreq_stale;
  // The fault held in FAULT_HELD, and its address
  fetch_fault_t held_fault_ex_q;
  logic [CVA6Cfg.VLEN-1:0] held_fault_vaddr_q;
  // A fault of the tag phase is found this cycle or held
  logic tag_fault_pending;
  // A fault of the tag phase is found, a redirection of this cycle aside
  logic tag_fault_found;
  // The response of this cycle, if any, is a fault: from the registers of
  // the fault sources
  logic rsp_is_fault;
  logic [CVA6Cfg.VLEN-1:0] fault_vaddr;

  // ---------------
  // Request
  // ---------------

  // A fetch is issued this cycle, and becomes the fetch in flight
  logic issue;
  // Every fetch in flight is discarded: flush of the controller or replay
  logic flush_all;
  // All the fetches in flight on a flush, the last one issued on a prediction
  logic flush_any;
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

  // No fetch issued: the slot of the fetch in flight is busy
  logic stall_inflight;

  logic tag_access_fault;
  assign arsp = arsp_i;
  pmp_fetch_check #(
      .CVA6Cfg(CVA6Cfg)
  ) i_pmp_fetch_check (
      .check_i(tag_state_q == TAG_HIT),
      .paddr_i(tag_paddr_q),
      .priv_lvl_i,
      .pmpcfg_i,
      .pmpaddr_i,
      .mseccfg_i,
      .access_fault_o(tag_access_fault)
  );
  assign tag_ex = add_access_fault(tag_translation_ex_q, tag_access_fault, v_i);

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
  // The replay discards every fetch in flight, the one in its tag phase
  // included: the responses are expected in order, and those after the
  // dropped one are on the path fetched again. It comes from a register, it
  // may abort.
  assign flush_all = flush_i || replay;

  assign flush_any = flush_all || flush_last_i;
  assign ypb_rvalid = ypb_fetch_rsp_i.rvalid;
  assign data_valid = ypb_rvalid && !flush_last_i && !inflight_discarded_q;
  assign req_paddr = CVA6Cfg.MmuPresent ? arsp.fetch_paddr : CVA6Cfg.PLEN'(req_vaddr_i);

  // A new fetch is issued in the cycle the data of the previous one arrives.
  // An aborted fetch never answers: its slot is free in the cycle it is
  // aborted.
  assign stall_inflight = inflight_valid_q && !ypb_rvalid && !abort_slot;
  // Built from registers, flush_last_i and flush_all only, never from the
  // response: the slave may build its response of the cycle from
  // flush_inflight, so a path from the response would loop. A fetch whose
  // translation was not done (ITLB miss) is aborted; so is one issued after
  // a fault, which ends the fetch stream until a redirection.
  // abort_slot leaves out the access check: a faulting fetch keeps its slot,
  // the fault ends the fetch stream anyway.
  assign abort_slot = tag_state_q != TAG_NONE &&
      (tag_state_q != TAG_HIT || flush_all || flush_last_i || fault_state_q != FAULT_NONE);
  assign abort_tag = abort_slot || (tag_state_q != TAG_NONE && tag_ex.valid);
  // ITLB miss of a fetch still useful. Not when a flush, a replay or a
  // prediction of the same cycle discards it: they redirect the PC
  // generation themselves.
  assign rewind = CVA6Cfg.MmuPresent && tag_state_q == TAG_MISS &&
      fault_state_q == FAULT_NONE && !flush_all && !flush_last_i;
  // The translation reported this cycle is taken; a fault reported for a
  // discarded address is taken as a miss, the address is translated again
  logic translation_taken;
  assign translation_taken = arsp.fetch_valid && !(arsp.fetch_exception.valid && stale_translation_q);
  // Decoded bit by bit, so that the fault bit stays off the path to
  // advance_o
  assign itlb_waiting = itlb_state_q[2];
  // The wait ends: the ITLB is filled
  assign itlb_filled = itlb_state_q[2] && itlb_state_q[1];
  assign itlb_faulted = itlb_state_q[2] && itlb_state_q[0];
  // The translation waited for faults, from the registered result of the walk
  assign itlb_fault_valid = itlb_faulted && !flush_all && !flush_last_i && fault_state_q != FAULT_SENT;
  // Without an MMU nor fetch checks no fetch fault exists. A fault already
  // returned ends the fetch stream: no later tag phase returns a fault.
  assign tag_fault_found = (CVA6Cfg.MmuPresent || FetchCheckFaults) &&
      fault_state_q != FAULT_SENT && (tag_state_q == TAG_HIT && tag_ex.valid || itlb_faulted);
  assign tag_fault = tag_fault_found && !flush_all && !flush_last_i;
  assign tag_fault_pending = tag_fault || fault_state_q == FAULT_HELD;

  assign areq_o.fetch_vaddr = (req_vaddr_i >> CVA6Cfg.FETCH_ALIGN_BITS) << CVA6Cfg.FETCH_ALIGN_BITS;
  assign areq_o.fetch_req = fault_state_q == FAULT_NONE;

  always_comb begin : issue_comb
    // The index goes out whatever the translation, and the PC generation
    // moves on: the tag phase aborts the fetch if its translation was not
    // done, and rewinds the PC generation on an ITLB miss. Neither the
    // translation nor the access check is on the path to the next PC.
    issue           = vreq && ypb_fetch_rsp_i.vgnt;
    fault_rsp_valid = 1'b0;
    // A fault of the tag phase is older than the fetch issued in the same
    // cycle. It is built from registers: the translation of the fetch
    // address of the cycle never reaches the fault response.
    if (tag_fault_pending) begin
      fault_rsp_valid = rsp_ready_i && !flush_all && !flush_last_i;
    end
  end

  assign advance_o = vreq && ypb_fetch_rsp_i.vgnt && !flush_all && !rewind && !vreq_stale;
  // The rewind requires no flush, the replay included: the two never come
  // together, and replay_pending_q is low on a rewind. The address is
  // selected by a register.
  assign refetch_o = replay || rewind;
  assign refetch_vaddr_o = replay_pending_q ? replay_vaddr_q : inflight_vaddr_q;

  // ---------------
  // Fetch in flight
  // ---------------

  always_comb begin : inflight_comb
    inflight_discarded_d = inflight_discarded_q;
    inflight_valid_d     = inflight_valid_q;
    if (ypb_rvalid || abort_tag) begin
      inflight_valid_d = 1'b0;
    end
    if (flush_any) begin
      inflight_discarded_d = 1'b1;
    end
    if (issue) begin
      inflight_discarded_d = 1'b0;
      inflight_valid_d     = 1'b1;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : inflight_ff
    if (!rst_ni) begin
      inflight_discarded_q <= '0;
      inflight_valid_q     <= '0;
      inflight_vaddr_q     <= '0;
    end else begin
      inflight_discarded_q <= inflight_discarded_d;
      inflight_valid_q     <= inflight_valid_d;
      if (issue) begin
        inflight_vaddr_q <= req_vaddr_i;
      end
    end
  end

  // A redirection ends the held or sent fault; a fault returned ends the
  // fetch stream
  always_comb begin : fault_fsm
    fault_state_d = fault_state_q;
    if (flush_all || flush_last_i) begin
      fault_state_d = FAULT_NONE;
    end else if (fault_rsp_valid) begin
      fault_state_d = FAULT_SENT;
    end else if (fault_state_q != FAULT_SENT) begin
      fault_state_d = tag_fault_pending && !rsp_ready_i ? FAULT_HELD : FAULT_NONE;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : translation_ff
    if (!rst_ni) begin
      stale_translation_q <= '0;
      fault_state_q       <= FAULT_NONE;
    end else begin
      fault_state_q <= fault_state_d;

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

  assign vreq = vreq_held ||
      !(req_hold_i || fault_state_q != FAULT_NONE || stall_inflight || flush_all || rewind ||
        (itlb_waiting && !itlb_filled));
  assign ypb_fetch_req_o.vreq = vreq;
  assign ypb_fetch_req_o.vaddr = req_vaddr_i;
  assign ypb_fetch_req_o.flush_inflight = abort_tag;
  assign ypb_fetch_req_o.flush_presented = 1'b0;
  // The slave takes the tag of an index it granted in the next cycle
  assign ypb_fetch_req_o.preq = tag_state_q != TAG_NONE && !abort_tag;
  assign ypb_fetch_req_o.paddr = {
    tag_paddr_q[CVA6Cfg.PLEN-1:CVA6Cfg.FETCH_ALIGN_BITS], {CVA6Cfg.FETCH_ALIGN_BITS{1'b0}}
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

  // The address is presented to the MMU from the rewind until its
  // translation is reported, or a redirection discards it. A fault is
  // taken from the second cycle of the wait, the translation of the rewind
  // cycle being that of the next address.
  // The fill is also taken from the translation of the address: the fill
  // reported one cycle ahead may come before the wait, in the cycle the
  // missing fetch is issued, and is not reported again.
  always_comb begin : itlb_fsm
    logic itlb_wait_next, itlb_fault_reported, itlb_hit_reported;
    itlb_wait_next = (rewind || itlb_waiting) && !(itlb_filled || itlb_fault_valid) && !flush_all && !flush_last_i;
    itlb_fault_reported = itlb_waiting && translation_taken && arsp.fetch_exception.valid;
    itlb_hit_reported = itlb_waiting && translation_taken && !arsp.fetch_exception.valid;
    if (!itlb_wait_next) itlb_state_d = ITLB_NONE;
    else if (arsp.fetch_valid_next && itlb_fault_reported) itlb_state_d = ITLB_FILLED_FAULT;
    else if (arsp.fetch_valid_next || itlb_hit_reported) itlb_state_d = ITLB_FILLED;
    else if (itlb_fault_reported) itlb_state_d = ITLB_FAULT;
    else itlb_state_d = ITLB_WALK;
  end

  // Decoded bit by bit, as the two conditions they encode
  assign vreq_held  = vreq_state_q[0];
  assign vreq_stale = vreq_state_q[1];

  // An index refused its grant is held; it becomes stale on a redirection
  // and stays stale until granted
  always_comb begin : vreq_fsm
    if (!vreq || ypb_fetch_rsp_i.vgnt) vreq_state_d = VREQ_NONE;
    else if (vreq_stale || flush_all || flush_last_i || rewind) vreq_state_d = VREQ_HELD_STALE;
    else vreq_state_d = VREQ_HELD;
  end

  // A held index whose address a redirection made stale is aborted
  always_comb begin : tag_fsm
    if (!issue) tag_state_d = TAG_NONE;
    else if (flush_all || rewind || vreq_stale) tag_state_d = TAG_STALE;
    else if (!translation_taken) tag_state_d = TAG_MISS;
    else tag_state_d = TAG_HIT;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : tag_ff
    if (~rst_ni) begin
      tag_state_q          <= TAG_NONE;
      tag_translation_ex_q <= '0;
      tag_paddr_q          <= '0;
      itlb_state_q         <= ITLB_NONE;
      itlb_ex_q            <= '0;
      vreq_state_q         <= VREQ_NONE;
      held_fault_ex_q      <= '0;
      held_fault_vaddr_q   <= '0;
    end else begin
      if (tag_fault && fault_state_q != FAULT_HELD) begin
        held_fault_ex_q    <= itlb_fault_valid ? itlb_ex_q : tag_ex;
        held_fault_vaddr_q <= inflight_vaddr_q;
      end
      tag_state_q <= tag_state_d;
      tag_translation_ex_q <= translation_taken ? to_fetch_fault(arsp.fetch_exception) : '0;
      tag_paddr_q <= req_paddr;
      itlb_state_q <= itlb_state_d;
      itlb_ex_q <= to_fetch_fault(arsp.fetch_exception);
      vreq_state_q <= vreq_state_d;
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
  // of the same cycle. A fault of the tag phase not returned with a fetch
  // block means a redirection or a realigner not ready: the block is then
  // dropped by flush_last_i, by a replay, or taken with a flush of the
  // controller that discards it.
  //
  // A block or a fault arriving with a pending replay belongs to the path
  // fetched again: dropped too. Neither is masked by a flush: the realigner
  // takes it first.
  assign rsp_valid_o = (data_valid && !rsp_dropped || fault_rsp_valid) && !replay_pending_q;
  assign rsp_is_fault = tag_fault_found || fault_state_q == FAULT_HELD;
  assign rsp_vaddr_o = rsp_is_fault ? fault_vaddr : inflight_vaddr_q;
  assign inflight_vaddr_o = inflight_vaddr_q;
  assign rsp_data_o = rsp_is_fault ? '0 : ypb_fetch_rsp_i.rdata;
  // A fault, page or access fault, is returned without data
  assign rsp_ex_valid_o = rsp_is_fault;

  // A fault of the tag phase belongs to the fetch in flight, a held fault to
  // its registered address. With no fault pending, the address of this
  // cycle, whose translation the MMU reports this cycle.
  assign fault_vaddr = !tag_fault_pending ? req_vaddr_i :
                       fault_state_q == FAULT_HELD ? held_fault_vaddr_q : inflight_vaddr_q;

  // The exception of the fault returned: held, found in the tag phase, or
  // reported by the MMU after an ITLB miss
  fetch_fault_t fault_ex;
  assign fault_ex = !tag_fault_pending ? to_fetch_fault(
      arsp.fetch_exception
  ) : fault_state_q == FAULT_HELD ? held_fault_ex_q : itlb_fault_valid ? itlb_ex_q : tag_ex;

  always_comb begin
    rsp_ex_o = to_exception(fault_ex);
    // tval is the address the fetch started from, not the aligned block
    if (CVA6Cfg.TvalEn)
      rsp_ex_o.tval = {
        {(CVA6Cfg.XLEN - CVA6Cfg.VLEN) {1'b0}},
        (CVA6Cfg.MmuPresent || tag_fault_pending) ? fault_vaddr : inflight_vaddr_q
      };
    // As tval, the GPA of a guest-page fault on the final translation
    // (tinst 0) is that of the address the fetch started from. A fault of
    // an implicit access keeps the GPA of its PTE, and zero stays zero.
    if (Tval2FromStart && fault_ex.guest_page_fault && fault_ex.tinst == '0 && fault_ex.tval2 != '0)
      rsp_ex_o.tval2[CVA6Cfg.FETCH_ALIGN_BITS-1:0] = fault_vaddr[CVA6Cfg.FETCH_ALIGN_BITS-1:0];
  end

  //pragma translate_off
  // A non-idempotent region is never an execute region (checked in cva6.sv),
  // and the access check aborts the fetch: a fetch never reads such a region
  logic paddr_is_nonidempotent;
  assign paddr_is_nonidempotent = config_pkg::is_inside_nonidempotent_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, ypb_fetch_req_o.paddr}
  );
  ni_fetch_never_sent :
  assert property (@(posedge clk_i) disable iff (~rst_ni)
        !(CVA6Cfg.NonIdemPotenceEn && ypb_fetch_req_o.preq && paddr_is_nonidempotent))
  else `ASSERT_ERROR("[frontend] instruction fetch sent to a non-idempotent region");
  //pragma translate_on

endmodule
