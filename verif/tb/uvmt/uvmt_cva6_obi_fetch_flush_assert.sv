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
// Checks and coverage of the flush sideband of the OBI fetch port
// (obi_fetch_flush). The slave answers the given-up fetches with poisoned
// data: a core that used one would fail its test.

module uvmt_cva6_obi_fetch_flush_assert (
    uvma_obi_memory_if obi
);

  import uvm_pkg::*;

  localparam string Tag = "OBI_FETCH_FLUSH";

  // Transactions granted and not answered yet, as seen by the slave
  int unsigned outstanding_q;
  always_ff @(posedge obi.clk or negedge obi.reset_n) begin
    if (!obi.reset_n) outstanding_q <= 0;
    else
      outstanding_q <= outstanding_q + int'(obi.req === 1'b1 && obi.gnt === 1'b1)
                                     - int'(obi.rvalid === 1'b1 && obi.rready === 1'b1);
  end

  logic inflight, presented, req, gnt;
  assign inflight  = obi.flush_inflight === 1'b1;
  assign presented = obi.flush_presented === 1'b1;
  assign req       = obi.req === 1'b1;
  assign gnt       = obi.gnt === 1'b1;

  // A request refused in the previous cycle (the master holds it)
  logic refused_q;
  always_ff @(posedge obi.clk or negedge obi.reset_n) begin
    if (!obi.reset_n) refused_q <= 1'b0;
    else refused_q <= req && !gnt;
  end

  default clocking @(posedge obi.clk);
  endclocking
  default disable iff (!obi.reset_n);

  // presented only with inflight
  a_presented_inflight :
  assert property (presented |-> inflight)
  else `uvm_error(Tag, "flush_presented without flush_inflight")

  // presented: exactly the request refused in the cycle before
  a_presented_req :
  assert property (presented |-> req)
  else `uvm_error(Tag, "flush_presented without a request presented")
  a_presented_refused :
  assert property (presented |-> refused_q)
  else `uvm_error(Tag, "flush_presented on a request not refused in the cycle before")
  a_refused_presented :
  assert property (inflight && refused_q |-> presented)
  else `uvm_error(Tag, "flush_inflight with a refused request held, without flush_presented")

  // inflight: only with a transaction to give up
  a_inflight_outstanding :
  assert property (inflight |-> outstanding_q > 0 || req)
  else `uvm_error(Tag, "flush_inflight with no transaction outstanding or presented")

  // A slave that uses the sideband grants the request of the flush cycle
  a_slave_grants_flush :
  assert property (inflight && req && !obi.flush_ignore |-> gnt)
  else `uvm_error(Tag, "slave did not grant the request presented with a flush")

  // Coverage
  c_inflight :
  cover property (inflight);
  c_presented :
  cover property (presented);
  c_presented_gnt :
  cover property (presented && gnt);
  c_presented_no_gnt :
  cover property (presented && !gnt);
  // One fetch at most is outstanding at a flush
  c_inflight_outstanding :
  cover property (inflight && !presented && outstanding_q >= 1);
  c_inflight_ignore :
  cover property (inflight && obi.flush_ignore);
  c_presented_ignore :
  cover property (presented && obi.flush_ignore);
  c_flushed_rsp_poisoned :
  cover property (obi.rvalid === 1'b1 && obi.err === 1'b1 && obi.rdata[31:0] === 32'hDEAD_BEEF);

endmodule : uvmt_cva6_obi_fetch_flush_assert
