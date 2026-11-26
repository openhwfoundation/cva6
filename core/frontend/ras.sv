//Copyright (C) 2018 to present,
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 2.0 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-2.0. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Contributors:
//   Florian Zaruba, ETH Zurich - Original Author
//   Luis Vitorio Cargnini, IEEE
//   Yannick Casamatta, Thales

// Description: Return address stack
//
// Stack: circular buffer of DEPTH entries, with a pointer to the top entry
// and the number of valid entries. A pop only moves the pointer down, the
// entry stays in the buffer. A push on a full stack overwrites the oldest
// entry.
//
// The stack is updated before the branches are resolved: a misprediction
// does not undo the pushes and pops of the instructions it drops.
//
// Ports, by group: clock, reset and flush; stack push/pop and top entry.

module ras #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,

    // Empty the stack - CONTROLLER
    input logic flush_bp_i,

    // Stack
    // Push push_addr_i - FRONTEND
    input logic push_i,
    // Pop the top entry; with push_i, replace it - FRONTEND
    input logic pop_i,
    input logic [CVA6Cfg.VLEN-1:0] push_addr_i,
    // Top entry of the stack, valid when the stack is not empty - FRONTEND
    output logic top_valid_o,
    output logic [CVA6Cfg.VLEN-1:0] top_addr_o
);

  localparam int unsigned DEPTH = CVA6Cfg.RASDepth > 0 ? CVA6Cfg.RASDepth : 1;
  localparam int unsigned TOP_INDEX_BITS = DEPTH > 1 ? $clog2(DEPTH) : 1;
  localparam int unsigned DEPTH_BITS = $clog2(DEPTH + 1);

  typedef struct packed {
    logic [TOP_INDEX_BITS-1:0]          top_index;
    logic [DEPTH_BITS-1:0]              depth;
    logic [DEPTH-1:0][CVA6Cfg.VLEN-1:0] entries;
  } ras_state_t;

  ras_state_t state_d, state_q;

  // The top entry is valid while the stack holds an entry pushed since the
  // last flush and not popped, DEPTH at most
  assign top_addr_o  = state_q.entries[state_q.top_index];
  assign top_valid_o = (state_q.depth != 0);

  always_comb begin
    state_d = state_q;

    // A pop and a push together replace the top entry
    if (pop_i && push_i) begin
      state_d.entries[state_q.top_index] = push_addr_i;
      if (state_q.depth == 0) state_d.depth = 1;
    end else if (push_i) begin
      state_d.top_index = (state_q.top_index == TOP_INDEX_BITS'(DEPTH - 1)) ? '0 :
          state_q.top_index + 1;
      state_d.entries[state_d.top_index] = push_addr_i;
      if (state_q.depth != DEPTH_BITS'(DEPTH)) state_d.depth = state_q.depth + 1;
    end else if (pop_i && state_q.depth != 0) begin
      state_d.top_index = (state_q.top_index == 0) ? TOP_INDEX_BITS'(DEPTH - 1) :
          state_q.top_index - 1;
      state_d.depth = state_q.depth - 1;
    end

    if (flush_bp_i) begin
      state_d = '0;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      state_q <= '0;
    end else begin
      state_q <= state_d;
    end
  end
endmodule
