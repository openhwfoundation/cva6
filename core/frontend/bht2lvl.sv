// Copyright 2025 ETH Zurich and University of Bologna.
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
//   Gianmarco Ottavi, University of Bologna - Original Author
//   Yannick Casamatta, Thales
//
// Description: Branch history table with private history
//
// Each entry keeps the last outcomes of its branch and one 2-bit counter
// per history value. NR_ROWS x NR_COLUMNS entries: one row per fetch block,
// one column per fragment (MIN_INSTR_WIDTH bits) of the block, as in bht.sv.
//
// Lookup: the row of the fetch block in flight is read, from the registered
// address of the fetch; each column gives the counter selected by the
// history of its entry. The row is stored for the block by
// frontend_bp_tables, which gives each instruction the prediction of its
// column.
//
// Update: from the resolved branches. update_valid_o and update_taken_o
// (the prediction of the entry with its new history and counters) let
// frontend_bp_tables apply the update to its row store. An update of the row
// read in the same cycle is forwarded to the lookup.
//
// Flip-flops only, on FPGA too.

module bht2lvl #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type bht_update_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Reset every entry to its reset value - CONTROLLER
    input logic flush_bp_i,
    // Address of the fetch block whose row is read - FETCH_IF
    input logic [CVA6Cfg.VLEN-1:0] lookup_addr_i,
    // Outcome of a resolved branch, to update its entry - EXECUTE
    input bht_update_t update_i,
    // Row of the fetch block, one prediction per column - BP_TABLES
    output ariane_pkg::bht_prediction_t [CVA6Cfg.BHTElmtPerFetchAddr-1:0] lookup_o,
    // The entry of update_i.pc is updated this cycle - BP_TABLES
    output logic update_valid_o,
    // Prediction of that entry once updated - BP_TABLES
    output logic update_taken_o
);

  // The PC bits below the fragment alignment are always zero
  localparam int unsigned INSTR_ALIGN_BITS = CVA6Cfg.FRAGMENT_OFFSET_BITS;
  localparam int unsigned NR_COLUMNS = CVA6Cfg.BHTElmtPerFetchAddr;
  localparam int unsigned NR_ROWS = CVA6Cfg.BHTEntries / NR_COLUMNS;
  localparam int unsigned COLUMN_BITS = CVA6Cfg.FETCH_FRAGMENT_BITS;
  localparam int unsigned ROW_BITS = $clog2(NR_ROWS);
  localparam int unsigned COLUMN_INDEX_WIDTH = COLUMN_BITS > 0 ? COLUMN_BITS : 1;
  localparam int unsigned ROW_INDEX_WIDTH = ROW_BITS > 0 ? ROW_BITS : 1;

  // An update keeps the BHTHist-1 most recent outcomes of the history and
  // shifts in the new one
  if (CVA6Cfg.BHTHist < 2) begin : gen_history_check
    $fatal(1, "[bht2lvl] BHTHist must be at least 2");
  end

  typedef struct packed {
    logic valid;
    logic [CVA6Cfg.BHTHist-1:0] history;
    logic [2**CVA6Cfg.BHTHist-1:0][1:0] saturation_counter;
  } bht_entry_t;

  // Reset value of an entry, counters weakly taken: a constant rather than
  // a loop of nonblocking assignments to array elements, which Verilator
  // does not support
  localparam bht_entry_t BHT_RESET_VALUE = '{
      valid: 1'b0,
      history: '0,
      saturation_counter: {2 ** CVA6Cfg.BHTHist{2'b10}}
  };

  bht_entry_t bht_d[NR_ROWS-1:0][NR_COLUMNS-1:0];
  bht_entry_t bht_q[NR_ROWS-1:0][NR_COLUMNS-1:0];

  logic [ROW_INDEX_WIDTH-1:0] lookup_row_index;
  logic [ROW_INDEX_WIDTH-1:0] update_row_index;
  logic [COLUMN_INDEX_WIDTH-1:0] update_column_index;
  logic [CVA6Cfg.BHTHist-1:0] update_history;

  if (ROW_BITS > 0) begin : gen_row
    assign lookup_row_index = lookup_addr_i[INSTR_ALIGN_BITS+COLUMN_BITS+:ROW_INDEX_WIDTH];
    assign update_row_index = update_i.pc[INSTR_ALIGN_BITS+COLUMN_BITS+:ROW_INDEX_WIDTH];
  end else begin : gen_no_row
    assign lookup_row_index = '0;
    assign update_row_index = '0;
  end
  if (COLUMN_BITS > 0) begin : gen_update_column
    assign update_column_index = update_i.pc[INSTR_ALIGN_BITS+:COLUMN_INDEX_WIDTH];
  end else begin : gen_no_update_column
    assign update_column_index = '0;
  end

  assign update_history = bht_q[update_row_index][update_column_index].history;

  function automatic logic [1:0] next_counter(input logic [1:0] counter, input logic taken);
    if (taken) return (counter == 2'b11) ? counter : counter + 1;
    else return (counter == 2'b00) ? counter : counter - 1;
  endfunction

  // The entry updated, with its new history and counter
  bht_entry_t updated_entry;
  always_comb begin : update_entry
    updated_entry = bht_q[update_row_index][update_column_index];
    updated_entry.valid = 1'b1;
    updated_entry.saturation_counter[update_history] = next_counter(
      bht_q[update_row_index][update_column_index].saturation_counter[update_history],
      update_i.taken
    );
    updated_entry.history = {update_history[CVA6Cfg.BHTHist-2:0], update_i.taken};
  end

  // A flush drops the update
  assign update_valid_o = update_i.valid && !flush_bp_i;
  assign update_taken_o = updated_entry.saturation_counter[updated_entry.history][1];

  // The counter selected by the history of the entry predicts. Read during
  // write: the entry updated this cycle is read with its new value, so that
  // the row stored for the block misses no update.
  for (genvar column = 0; column < NR_COLUMNS; column++) begin : gen_lookup
    bht_entry_t entry;
    assign entry = bht_q[lookup_row_index][column];
    always_comb begin
      lookup_o[column].valid = entry.valid;
      lookup_o[column].taken = entry.saturation_counter[entry.history][1];
      if (update_valid_o && update_row_index == lookup_row_index &&
          update_column_index == COLUMN_INDEX_WIDTH'(column)) begin
        lookup_o[column].valid = 1'b1;
        lookup_o[column].taken = update_taken_o;
      end
    end
  end

  always_comb begin : update_bht
    bht_d = bht_q;
    if (update_i.valid) begin
      bht_d[update_row_index][update_column_index] = updated_entry;
    end
  end

  for (genvar i = 0; i < NR_ROWS; i++) begin : gen_ff_rows
    for (genvar j = 0; j < NR_COLUMNS; j++) begin : gen_ff_columns
      always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
          bht_q[i][j] <= BHT_RESET_VALUE;
        end else begin
          if (flush_bp_i) begin
            bht_q[i][j] <= BHT_RESET_VALUE;
          end else begin
            bht_q[i][j] <= bht_d[i][j];
          end
        end
      end
    end
  end

endmodule
