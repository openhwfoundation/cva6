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
// Date: 25.04.2017
// Description: Store queue persists store requests and pushes them to memory
//              if they are no longer speculative

`include "utils_macros.svh"

module store_buffer
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type ypb_store_req_t = logic,
    parameter type ypb_store_rsp_t = logic
) (
    input logic clk_i,  // Clock
    input logic rst_ni,  // Asynchronous reset active low
    input logic flush_i,  // if we flush we need to pause the transactions on the memory
                          // otherwise we will run in a deadlock with the memory arbiter
    output logic         no_st_pending_o, // non-speculative queue is empty (e.g.: everything is committed to the memory hierarchy)
    output logic         store_buffer_empty_o, // there is no store pending in neither the speculative unit or the non-speculative queue

    input  logic [11:0]  page_offset_i,         // check for the page offset (the last 12 bit if the current load matches them)
    output logic         page_offset_matches_o, // the above input page offset matches -> let the store buffer drain

    input logic commit_i,  // commit the instruction which was placed there most recently
    output logic commit_ready_o,  // commit queue is ready to accept another commit request
    output logic ready_o,  // the store queue is ready to accept a new request
                           // it is only ready if it can unconditionally commit the instruction, e.g.:
                           // the commit buffer needs to be empty
    input logic valid_i,  // this is a valid store
    input  logic         valid_without_flush_i, // just tell if the address is valid which we are current putting and do not take any further action

    input  logic [CVA6Cfg.PLEN-1:0]  paddr_i,         // physical address of store which needs to be placed in the queue
    input logic [CVA6Cfg.XLEN-1:0] data_i,  // data which is placed in the queue
    input logic [(CVA6Cfg.XLEN/8)-1:0] be_i,  // byte enable in
    input logic [1:0] data_size_i,  // type of request we are making (e.g.: bytes to write)
    input ariane_pkg::fu_op cbo_op_i,  // type of cache block operation

    // D$ interface
    // Store cache response - DCACHE
    output ypb_store_req_t ypb_store_req_o,
    // Store cache request - DCACHE
    input  ypb_store_rsp_t ypb_store_rsp_i
);

  // the store queue has two parts:
  // 1. Speculative queue
  // 2. Commit queue which is non-speculative, e.g.: the store will definitely happen.
  struct packed {
    logic [CVA6Cfg.PLEN-1:0] address;
    logic [CVA6Cfg.XLEN-1:0] data;
    logic [(CVA6Cfg.XLEN/8)-1:0] be;
    logic [1:0] data_size;
    ariane_pkg::fu_op cbo_op;
    logic valid;  // this entry is valid, we need this for checking if the address offset matches
  }
      speculative_queue_n[DEPTH_SPEC-1:0],
      speculative_queue_q[DEPTH_SPEC-1:0],
      commit_queue_n[DEPTH_COMMIT-1:0],
      commit_queue_q[DEPTH_COMMIT-1:0];

  // keep a status count for both buffers
  logic [$clog2(DEPTH_SPEC):0] speculative_status_cnt_n, speculative_status_cnt_q;
  logic [$clog2(DEPTH_COMMIT):0] commit_status_cnt_n, commit_status_cnt_q;
  // Speculative queue
  logic [$clog2(DEPTH_SPEC)-1:0] speculative_read_pointer_n, speculative_read_pointer_q;
  logic [$clog2(DEPTH_SPEC)-1:0] speculative_write_pointer_n, speculative_write_pointer_q;
  // Commit Queue
  logic [$clog2(DEPTH_COMMIT)-1:0] commit_read_pointer_n, commit_read_pointer_q;
  logic [$clog2(DEPTH_COMMIT)-1:0] commit_write_pointer_n, commit_write_pointer_q;

  // ------------------------------------
  // In-flight store tracking (optional)
  // ------------------------------------
  // Between its grant and its acknowledge a store is held by neither queue, so
  // page_offset_matches_o would not report it and a colliding load could read
  // stale data. The page offsets of those stores are kept here and reported,
  // the page offset being what the load unit compares and what address
  // translation leaves unchanged. A depth of 0 generates none of this and
  // leaves a store done on its grant.
  localparam int unsigned DEPTH_INFLIGHT =
      CVA6Cfg.NrStoreInFlight > 0 ? CVA6Cfg.NrStoreInFlight : 1;
  localparam int unsigned INFLIGHT_CNT_W = $clog2(DEPTH_INFLIGHT + 1);

  logic [11:3] inflight_offset_q[DEPTH_INFLIGHT-1:0];
  logic inflight_valid_q[DEPTH_INFLIGHT-1:0];
  logic [INFLIGHT_CNT_W-1:0] inflight_cnt_q;
  logic inflight_matches;
  logic inflight_full;

  logic pending_rvalid_n, pending_rvalid_q;

  // A cache block operation only completes when the cache answers, so its
  // entry must be held until rvalid even in the configurations where a plain
  // store is considered done on its grant.
  logic commit_is_cbo, spec_is_cbo;
  assign commit_is_cbo = CVA6Cfg.RVZiCbom && (commit_queue_q[commit_read_pointer_q].cbo_op
                          inside {ariane_pkg::CBO_CLEAN, ariane_pkg::CBO_FLUSH,
                                  ariane_pkg::CBO_INVAL});
  assign spec_is_cbo = CVA6Cfg.RVZiCbom && (speculative_queue_q[speculative_read_pointer_q].cbo_op
                        inside {ariane_pkg::CBO_CLEAN, ariane_pkg::CBO_FLUSH,
                                ariane_pkg::CBO_INVAL});

  assign store_buffer_empty_o = (speculative_status_cnt_q == 0) & !valid_i & no_st_pending_o;
  // ----------------------------------------
  // Speculative Queue - Core Interface
  // ----------------------------------------
  always_comb begin : core_if
    automatic logic [$clog2(DEPTH_SPEC):0] speculative_status_cnt;
    speculative_status_cnt      = speculative_status_cnt_q;

    // default assignments
    speculative_read_pointer_n  = speculative_read_pointer_q;
    speculative_write_pointer_n = speculative_write_pointer_q;
    speculative_queue_n         = speculative_queue_q;
    // LSU interface
    // we are ready to accept a new entry and the input data is valid
    if (valid_i) begin
      speculative_queue_n[speculative_write_pointer_q].address = paddr_i;
      speculative_queue_n[speculative_write_pointer_q].data = data_i;
      speculative_queue_n[speculative_write_pointer_q].be = be_i;
      speculative_queue_n[speculative_write_pointer_q].data_size = data_size_i;
      speculative_queue_n[speculative_write_pointer_q].cbo_op = cbo_op_i;
      speculative_queue_n[speculative_write_pointer_q].valid = 1'b1;
      // advance the write pointer
      speculative_write_pointer_n = speculative_write_pointer_q + 1'b1;
      speculative_status_cnt++;
    end

    // evict the current entry out of this queue, the commit queue will thankfully take it and commit it
    // to the memory hierarchy
    if (commit_i) begin
      // invalidate
      speculative_queue_n[speculative_read_pointer_q].valid = 1'b0;
      // advance the read pointer
      speculative_read_pointer_n = speculative_read_pointer_q + 1'b1;
      speculative_status_cnt--;
    end

    speculative_status_cnt_n = speculative_status_cnt;

    // when we flush evict the speculative stores
    if (flush_i) begin
      // reset all valid flags
      for (int unsigned i = 0; i < DEPTH_SPEC; i++) speculative_queue_n[i].valid = 1'b0;

      speculative_write_pointer_n = speculative_read_pointer_n;
      // also reset the status count
      speculative_status_cnt_n = 'b0;
    end

    // we are ready if the speculative and the commit queue have a space left
    ready_o = CVA6Cfg.MmuPresent ? (speculative_status_cnt_n < (DEPTH_SPEC)) || commit_i : speculative_status_cnt_q < (DEPTH_SPEC);
  end

  // ----------------------------------------
  // Commit Queue - Memory Interface
  // ----------------------------------------

  logic direct_req_from_speculative;
  // the request sent from the speculative queue completes this cycle
  logic spec_done_now;
  assign spec_done_now = ((!CVA6Cfg.StoreAckOnGrant || spec_is_cbo) && ypb_store_rsp_i.rvalid) ||
      (CVA6Cfg.StoreAckOnGrant && !spec_is_cbo && ypb_store_rsp_i.pgnt);
  // we will never kill a request in the store buffer since we already know that the translation is valid
  // e.g.: a kill request will only be necessary if we are not sure if the requested memory address will result in a TLB fault

  assign ypb_store_req_o.vreq = '0;
  assign ypb_store_req_o.vaddr = '0;
  assign ypb_store_req_o.paddr = direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].address : commit_queue_q[commit_read_pointer_q].address;
  assign ypb_store_req_o.we = 1'b1;
  assign ypb_store_req_o.be = direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].be : commit_queue_q[commit_read_pointer_q].be;
  assign ypb_store_req_o.size = direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].data_size : commit_queue_q[commit_read_pointer_q].data_size;
  assign ypb_store_req_o.wdata = direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].data : commit_queue_q[commit_read_pointer_q].data;
  assign ypb_store_req_o.aid = '0;
  // A store is sent at commit: never given up
  assign ypb_store_req_o.flush_inflight = 1'b0;
  assign ypb_store_req_o.flush_presented = 1'b0;
  assign ypb_store_req_o.atop = ariane_pkg::AMO_NONE;
  assign ypb_store_req_o.cbo_op = direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].cbo_op : commit_queue_q[commit_read_pointer_q].cbo_op;
  assign ypb_store_req_o.cacheable = config_pkg::is_inside_cacheable_regions(
      CVA6Cfg,
      {
        {64 - CVA6Cfg.PLEN{1'b0}},
        direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].address : commit_queue_q[commit_read_pointer_q].address
      }  //TO DO CHECK GRANULARITY
  );
  assign ypb_store_req_o.bufferable = config_pkg::is_inside_bufferable_regions(
      CVA6Cfg,
      {
        {64 - CVA6Cfg.PLEN{1'b0}},
        direct_req_from_speculative ? speculative_queue_q[speculative_read_pointer_q].address : commit_queue_q[commit_read_pointer_q].address
      }
  );
  assign ypb_store_req_o.access_type = 1'b1;  //1 = data

  assign ypb_store_req_o.rready = '1;  //always ready

  always_comb begin : store_if
    automatic logic [$clog2(DEPTH_COMMIT):0] commit_status_cnt;
    commit_status_cnt           = commit_status_cnt_q;

    commit_ready_o              = (commit_status_cnt_q < DEPTH_COMMIT);
    // no store is pending if we don't have any element in the commit queue e.g.: it is empty
    // A granted but unacknowledged store is still pending for a fence.
    no_st_pending_o             = (commit_status_cnt_q == 0) && (inflight_cnt_q == 0);
    // default assignments
    commit_read_pointer_n       = commit_read_pointer_q;
    commit_write_pointer_n      = commit_write_pointer_q;

    commit_queue_n              = commit_queue_q;

    ypb_store_req_o.preq        = 1'b0;

    direct_req_from_speculative = 1'b0;

    pending_rvalid_n            = pending_rvalid_q;

    // if the entry in the commit queue is valid and not speculative anymore we can issue this instruction
    // A full in-flight tracking holds the request back: its address could no
    // longer be reported to the load unit.
    if (commit_queue_q[commit_read_pointer_q].valid && !inflight_full) begin
      ypb_store_req_o.preq = ((!CVA6Cfg.StoreAckOnGrant || commit_is_cbo) && pending_rvalid_q) ? 1'b0 : 1'b1;
      if (ypb_store_rsp_i.pgnt) pending_rvalid_n = 1'b1;

      if (((!CVA6Cfg.StoreAckOnGrant || commit_is_cbo) && ypb_store_rsp_i.rvalid) || (CVA6Cfg.StoreAckOnGrant && !commit_is_cbo && ypb_store_rsp_i.pgnt)) begin
        pending_rvalid_n = 1'b0;
        // we can evict it from the commit buffer
        commit_queue_n[commit_read_pointer_q].valid = 1'b0;
        // advance the read_pointer
        commit_read_pointer_n = commit_read_pointer_q + 1'b1;
        commit_status_cnt--;
      end
    end else if (speculative_queue_q[speculative_read_pointer_q].valid) begin
      // Direct path: the store committed this cycle is the speculative head and,
      // with the commit queue empty, the oldest store not yet sent.
      if (commit_i && (commit_status_cnt_q == 0) && !inflight_full) begin
        ypb_store_req_o.preq = ((!CVA6Cfg.StoreAckOnGrant || spec_is_cbo) && pending_rvalid_q) ? '0 : 1'b1;
        direct_req_from_speculative = 1'b1;
        // granted but not completed: it moves to the commit queue (below) and
        // waits there; a request completed now leaves nothing to wait for
        if (ypb_store_rsp_i.pgnt && !spec_done_now) pending_rvalid_n = 1'b1;
      end
    end

    // With StoreAckOnGrant a store is complete once granted and its rvalid is
    // ignored; otherwise it waits for rvalid. A CBO always waits for rvalid.

    // shift the store request from the speculative buffer to the non-speculative
    if (commit_i && !(spec_done_now && direct_req_from_speculative)) begin
      commit_queue_n[commit_write_pointer_q] = speculative_queue_q[speculative_read_pointer_q];
      commit_write_pointer_n = commit_write_pointer_n + 1'b1;
      commit_status_cnt++;
    end

    commit_status_cnt_n = commit_status_cnt;
  end

  // ------------------
  // Address Checker
  // ------------------
  // The load should return the data stored by the most recent store to the
  // same physical address.  The most direct way to implement this is to
  // maintain physical addresses in the store buffer.

  // Of course, there are other micro-architectural techniques to accomplish
  // the same thing: you can interlock and wait for the store buffer to
  // drain if the load VA matches any store VA modulo the page size (i.e.
  // bits 11:0).  As a special case, it is correct to bypass if the full VA
  // matches, and no younger stores' VAs match in bits 11:0.
  //
  // checks if the requested load is in the store buffer
  // page offsets are virtually and physically the same
  // A normal store only conflicts with a load to the same 8-byte word.
  // Cache-block operations act on the whole cache block, so a younger load
  // must also wait when it addresses a different word in the same block.
  function automatic logic load_matches_entry(input logic [11:0] load_page_offset,
                                              input logic [CVA6Cfg.PLEN-1:0] entry_address,
                                              input ariane_pkg::fu_op entry_cbo_op);
    if (CVA6Cfg.RVZiCbom && (entry_cbo_op inside {
          ariane_pkg::CBO_CLEAN,
          ariane_pkg::CBO_FLUSH,
          ariane_pkg::CBO_INVAL
        })) begin
      return load_page_offset[11:CVA6Cfg.DCACHE_OFFSET_WIDTH] ==
             entry_address[11:CVA6Cfg.DCACHE_OFFSET_WIDTH];
    end

    return load_page_offset[11:3] == entry_address[11:3];
  endfunction

  always_comb begin : address_checker
    page_offset_matches_o = 1'b0;

    // check if the LSBs are identical and the entry is valid
    for (int unsigned i = 0; i < DEPTH_COMMIT; i++) begin
      // Check if the page offset matches and whether the entry is valid, for the commit queue
      if (commit_queue_q[i].valid && load_matches_entry(
              page_offset_i, commit_queue_q[i].address, commit_queue_q[i].cbo_op
          )) begin
        page_offset_matches_o = 1'b1;
        break;
      end
    end

    for (int unsigned i = 0; i < DEPTH_SPEC; i++) begin
      // do the same for the speculative queue
      if (speculative_queue_q[i].valid && load_matches_entry(
              page_offset_i, speculative_queue_q[i].address, speculative_queue_q[i].cbo_op
          )) begin
        page_offset_matches_o = 1'b1;
        break;
      end
    end
    // or it matches with the entry we are currently putting into the queue
    if (valid_without_flush_i && load_matches_entry(page_offset_i, paddr_i, cbo_op_i)) begin
      page_offset_matches_o = 1'b1;
    end
    // or with a store that was granted but not acknowledged yet
    if (inflight_matches) begin
      page_offset_matches_o = 1'b1;
    end

  end

  // ------------------------------------
  // In-flight store FIFO
  // ------------------------------------
  if (CVA6Cfg.NrStoreInFlight > 0) begin : gen_store_inflight
    logic push, pop;

    // Grant and rvalid can land on the same cycle for a zero-latency bus, and
    // an acknowledge is only counted when something is tracked so that the
    // counter cannot underflow.
    assign push = ypb_store_req_o.preq && ypb_store_rsp_i.pgnt;
    assign pop = ypb_store_rsp_i.rvalid && (inflight_cnt_q != '0);
    assign inflight_full = (inflight_cnt_q == INFLIGHT_CNT_W'(DEPTH_INFLIGHT));

    always_comb begin : inflight_checker
      inflight_matches = 1'b0;
      for (int unsigned i = 0; i < DEPTH_INFLIGHT; i++) begin
        if (inflight_valid_q[i] && (inflight_offset_q[i] == page_offset_i[11:3])) begin
          inflight_matches = 1'b1;
        end
      end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin : p_inflight
      if (~rst_ni) begin
        inflight_offset_q <= '{default: 0};
        inflight_valid_q  <= '{default: 0};
        inflight_cnt_q    <= '0;
      end else begin
        if (pop) begin
          // oldest entry acknowledged: shift the queue down
          for (int unsigned i = 0; i < DEPTH_INFLIGHT - 1; i++) begin
            inflight_offset_q[i] <= inflight_offset_q[i+1];
            inflight_valid_q[i]  <= inflight_valid_q[i+1];
          end
          inflight_valid_q[DEPTH_INFLIGHT-1] <= 1'b0;
        end
        if (push) begin
          // append after the shift so a same-cycle push/pop keeps the order
          for (int unsigned i = 0; i < DEPTH_INFLIGHT; i++) begin
            if (INFLIGHT_CNT_W'(i) == (pop ? inflight_cnt_q - 1 : inflight_cnt_q)) begin
              // the address handed to the bus, not the one being enqueued
              inflight_offset_q[i] <= ypb_store_req_o.paddr[11:3];
              inflight_valid_q[i]  <= 1'b1;
            end
          end
        end
        inflight_cnt_q <= inflight_cnt_q + INFLIGHT_CNT_W'(push) - INFLIGHT_CNT_W'(pop);
      end
    end
  end else begin : gen_no_store_inflight
    assign inflight_matches = 1'b0;
    assign inflight_full = 1'b0;
    always_comb begin
      inflight_offset_q = '{default: 0};
      inflight_valid_q  = '{default: 0};
      inflight_cnt_q    = '0;
    end
  end


  // registers
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_spec
    if (~rst_ni) begin
      for (int unsigned i = 0; i < DEPTH_SPEC; i++) begin
        speculative_queue_q[i] <= '0;
      end
      speculative_read_pointer_q  <= '0;
      speculative_write_pointer_q <= '0;
      speculative_status_cnt_q    <= '0;
      pending_rvalid_q            <= 1'b0;
    end else begin
      speculative_queue_q         <= speculative_queue_n;
      speculative_read_pointer_q  <= speculative_read_pointer_n;
      speculative_write_pointer_q <= speculative_write_pointer_n;
      speculative_status_cnt_q    <= speculative_status_cnt_n;
      pending_rvalid_q            <= pending_rvalid_n;
    end
  end

  // registers
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_commit
    if (~rst_ni) begin
      for (int unsigned i = 0; i < DEPTH_COMMIT; i++) begin
        commit_queue_q[i] <= '0;
      end
      commit_read_pointer_q  <= '0;
      commit_write_pointer_q <= '0;
      commit_status_cnt_q    <= '0;
    end else begin
      commit_queue_q         <= commit_queue_n;
      commit_read_pointer_q  <= commit_read_pointer_n;
      commit_write_pointer_q <= commit_write_pointer_n;
      commit_status_cnt_q    <= commit_status_cnt_n;
    end
  end

  ///////////////////////////////////////////////////////
  // assertions
  ///////////////////////////////////////////////////////

  //pragma translate_off
  speculative_buffer_overflow :
  assert property (@(posedge clk_i) rst_ni && (speculative_status_cnt_q == DEPTH_SPEC) |-> !valid_i)
  else
    `ASSERT_ERROR(
        "[Speculative Queue] You are trying to push new data although the buffer is not ready");

  speculative_buffer_underflow :
  assert property (@(posedge clk_i) rst_ni && (speculative_status_cnt_q == 0) |-> !commit_i)
  else
    `ASSERT_ERROR("[Speculative Queue] You are committing although there are no stores to commit");

  commit_buffer_overflow :
  assert property (@(posedge clk_i) rst_ni && (commit_status_cnt_q == DEPTH_COMMIT) |-> !commit_i)
  else `ASSERT_ERROR("[Commit Queue] You are trying to commit a store although the buffer is full");
  //pragma translate_on
endmodule



