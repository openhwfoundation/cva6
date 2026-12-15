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
// Date: 20.09.2018
// Description: Buffers AMO requests
// This unit buffers an atomic memory operation for the cache subsystem.
// Furthermore it handles interfacing with the commit stage

module amo_buffer #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type ypb_amo_req_t = logic,
    parameter type ypb_amo_rsp_t = logic
) (
    input logic clk_i,   // Clock
    input logic rst_ni,  // Asynchronous reset active low
    input logic flush_i, // pipeline flush

    input logic valid_i,  // AMO is valid
    output logic ready_o,  // AMO unit is ready
    input ariane_pkg::amo_t amo_op_i,  // AMO Operation
    input  logic [CVA6Cfg.PLEN-1:0]      paddr_i,            // physical address of store which needs to be placed in the queue
    input logic [CVA6Cfg.XLEN-1:0] data_i,  // data which is placed in the queue
    input logic [1:0] data_size_i,  // type of request we are making (e.g.: bytes to write)
    // D$
    // AMO request - DCACHE
    output ypb_amo_req_t ypb_amo_req_o,
    // AMO response - DCACHE
    input ypb_amo_rsp_t ypb_amo_rsp_i,
    // AMO response with rdata turned into the value of rd - COMMIT_STAGE
    output ypb_amo_rsp_t amo_rsp_o,
    // Auxiliary signals
    input logic amo_valid_commit_i,  // We have a valid AMO in the commit stage
    input logic no_st_pending_i  // there is currently no store pending anymore
);
  logic flush_amo_buffer;
  logic amo_valid;
  // the AMO at the head of the buffer was granted and waits for its response
  logic amo_sent_d, amo_sent_q;

  typedef struct packed {
    ariane_pkg::amo_t        op;
    logic [CVA6Cfg.PLEN-1:0] paddr;
    logic [CVA6Cfg.XLEN-1:0] data;
    logic [1:0]              size;
  } amo_op_t;

  amo_op_t amo_data_in, amo_data_out;

  assign amo_data_in.op = amo_op_i;
  assign amo_data_in.data = data_i;
  assign amo_data_in.paddr = paddr_i;
  assign amo_data_in.size = data_size_i;

  // validate this request as soon as all stores have drained and the AMO is in the commit stage.
  // The AMO stays in the buffer until its response: no younger, speculative AMO is accepted
  // or sent meanwhile.
  assign ypb_amo_req_o.vreq = '0;
  assign ypb_amo_req_o.vaddr = '0;
  assign ypb_amo_req_o.preq = no_st_pending_i & amo_valid_commit_i & amo_valid & !amo_sent_q;
  assign ypb_amo_req_o.paddr = amo_data_out.paddr;
  assign ypb_amo_req_o.we = 1'b1;
  assign ypb_amo_req_o.be = CVA6Cfg.IS_XLEN64 ? ariane_pkg::be_gen(
      amo_data_out.paddr[2:0], amo_data_out.size
  ) : ariane_pkg::be_gen_32(
      amo_data_out.paddr[1:0], amo_data_out.size
  );
  assign ypb_amo_req_o.size = amo_data_out.size;
  assign ypb_amo_req_o.wdata = amo_data_out.data;
  assign ypb_amo_req_o.aid = '0;
  // An AMO is sent at commit: never given up
  assign ypb_amo_req_o.flush_inflight = 1'b0;
  assign ypb_amo_req_o.flush_presented = 1'b0;
  assign ypb_amo_req_o.atop = amo_data_out.op;
  assign ypb_amo_req_o.cbo_op = ariane_pkg::CBO_NONE;
  assign ypb_amo_req_o.cacheable = config_pkg::is_inside_cacheable_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, amo_data_out.paddr}  //TO DO CHECK GRANULARITY
  );
  assign ypb_amo_req_o.bufferable = config_pkg::is_inside_bufferable_regions(
      CVA6Cfg, {{64 - CVA6Cfg.PLEN{1'b0}}, amo_data_out.paddr}
  );
  assign ypb_amo_req_o.access_type = 1'b1;  //1 = data
  assign ypb_amo_req_o.rready = amo_valid_commit_i;


  // only flush if we are currently not committing the AMO, unless respons rvalid just arrived, in that case we do need to flush
  // e.g.: it is not speculative anymore
  assign flush_amo_buffer = flush_i & (!amo_valid_commit_i || ypb_amo_rsp_i.rvalid);

  always_comb begin
    amo_sent_d = amo_sent_q;
    if (ypb_amo_req_o.preq && ypb_amo_rsp_i.pgnt) amo_sent_d = 1'b1;
    if ((ypb_amo_rsp_i.rvalid && ypb_amo_req_o.rready) || flush_amo_buffer) amo_sent_d = 1'b0;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) amo_sent_q <= 1'b0;
    else amo_sent_q <= amo_sent_d;
  end

  cva6_fifo_v3 #(
      .DEPTH  (1),
      .dtype  (amo_op_t),
      .FPGA_EN(CVA6Cfg.FpgaEn)
  ) i_amo_fifo (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .flush_i   (flush_amo_buffer),
      .testmode_i(1'b0),
      .full_o    (amo_valid),
      .empty_o   (ready_o),
      .usage_o   (),                                             // left open
      .data_i    (amo_data_in),
      .push_i    (valid_i),
      .data_o    (amo_data_out),
      .pop_i     (ypb_amo_rsp_i.rvalid && ypb_amo_req_o.rready)
  );

  // -------------------
  // Response alignment
  // -------------------
  // Like a load, the AMO response returns its data on the byte lanes of be:
  // a word AMO on RV64 finds the old value (or the SC status) in the half
  // selected by paddr[2]. The AMO stays at the head of the FIFO until its
  // response is accepted, so its address and size are known here. The word
  // is sign-extended into rd (LR.W, SC.W and AMO*.W write sign-extended values).
  logic [31:0] amo_rdata_word;

  if (CVA6Cfg.IS_XLEN64) begin : gen_amo_rdata_64
    assign amo_rdata_word = amo_data_out.paddr[2] ? ypb_amo_rsp_i.rdata[63:32] :
        ypb_amo_rsp_i.rdata[31:0];
  end else begin : gen_amo_rdata_32
    assign amo_rdata_word = ypb_amo_rsp_i.rdata[31:0];
  end

  always_comb begin
    amo_rsp_o = ypb_amo_rsp_i;
    if (amo_data_out.size == 2'b10) begin
      amo_rsp_o.rdata = CVA6Cfg.XLEN'(signed'(amo_rdata_word));
    end
  end

  //pragma translate_off
  // An AMO in flight is the instruction at commit, which waits for its response:
  // rready stays high and the AMO is not flushed until the response comes.
  amo_sent_implies_commit_assert :
  assert property (@(posedge clk_i) disable iff (!rst_ni) amo_sent_q |-> amo_valid_commit_i)
  else $error("[amo_buffer] AMO in flight while the commit stage no longer waits for it");
  //pragma translate_on

endmodule
