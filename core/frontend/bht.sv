// Copyright 2018 - 2019 ETH Zurich and University of Bologna.
// Copyright 2023 - Thales for additional contribution.
// Copyright 2024 - PlanV Technologies for additional contribution.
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
//   Sebastien Jacq, Thales
//   Angela Gonzalez, PlanV Technologies
//   Yannick Casamatta, Thales

// Description: Branch history table, 2-bit saturating counters
//
// NR_ROWS x NR_COLUMNS entries: one row per fetch block, one column per
// fragment (MIN_INSTR_WIDTH bits) of the block. The column is given by the
// PC bits just above the fragment alignment, the row by the bits above.
//
// Lookup: the row of the fetch block in flight is read, from the registered
// address of the fetch, and stored by frontend_bp_tables for the block,
// which gives each instruction the prediction of its column.
//
// Update: from the resolved branches, except in debug mode. update_valid_o
// and update_taken_o (the prediction of the updated counter) let
// frontend_bp_tables apply the update to its row store. An update of the row
// read in the same cycle is forwarded to the lookup.
//
// Flip-flops on ASIC, distributed RAM on FPGA (flush_bp_i is not supported
// on FPGA).

module bht #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type bht_update_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Invalidate every entry - CONTROLLER
    input logic flush_bp_i,
    // Debug mode state - CSR
    input logic debug_mode_i,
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

  logic [ROW_INDEX_WIDTH-1:0] lookup_row_index;
  logic [ROW_INDEX_WIDTH-1:0] update_row_index;
  logic [COLUMN_INDEX_WIDTH-1:0] update_column_index;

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

  logic update_en;
  assign update_en = update_i.valid && (!CVA6Cfg.DebugEn || !debug_mode_i);
  // The flip-flops drop an update on a flush, the FPGA RAM does not
  assign update_valid_o = update_en && (CVA6Cfg.FpgaEn || !flush_bp_i);

  function automatic logic [1:0] next_counter(input logic [1:0] counter, input logic taken);
    if (taken) return (counter == 2'b11) ? counter : counter + 1;
    else return (counter == 2'b00) ? counter : counter - 1;
  endfunction

  // The row read, and the counter of the updated entry before the update
  ariane_pkg::bht_t [NR_COLUMNS-1:0] lookup_row;
  logic [1:0] update_counter, updated_counter;

  assign updated_counter = next_counter(update_counter, update_i.taken);
  assign update_taken_o  = updated_counter[1];

  // Read during write: the entry updated this cycle is read with its new
  // value, so that the row stored for the block misses no update
  for (genvar column = 0; column < NR_COLUMNS; column++) begin : gen_lookup
    always_comb begin
      lookup_o[column].valid = lookup_row[column].valid;
      lookup_o[column].taken = lookup_row[column].saturation_counter[1];
      if (update_valid_o && update_row_index == lookup_row_index &&
          update_column_index == COLUMN_INDEX_WIDTH'(column)) begin
        lookup_o[column].valid = 1'b1;
        lookup_o[column].taken = update_taken_o;
      end
    end
  end

  if (!CVA6Cfg.FpgaEn) begin : gen_asic_bht  // ASIC TARGET

    ariane_pkg::bht_t bht_d[NR_ROWS-1:0][NR_COLUMNS-1:0], bht_q[NR_ROWS-1:0][NR_COLUMNS-1:0];

    for (genvar column = 0; column < NR_COLUMNS; column++) begin : gen_read_column
      assign lookup_row[column] = bht_q[lookup_row_index][column];
    end
    assign update_counter = bht_q[update_row_index][update_column_index].saturation_counter;

    always_comb begin : update_bht
      bht_d = bht_q;
      if (update_en) begin
        bht_d[update_row_index][update_column_index].valid = 1'b1;
        bht_d[update_row_index][update_column_index].saturation_counter = updated_counter;
      end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        for (int unsigned i = 0; i < NR_ROWS; i++) begin
          for (int unsigned j = 0; j < NR_COLUMNS; j++) begin
            bht_q[i][j] <= '0;
          end
        end
      end else begin
        // Invalidate every entry, counters back to weakly taken
        if (flush_bp_i) begin
          for (int unsigned i = 0; i < NR_ROWS; i++) begin
            for (int unsigned j = 0; j < NR_COLUMNS; j++) begin
              bht_q[i][j].valid <= 1'b0;
              bht_q[i][j].saturation_counter <= 2'b10;
            end
          end
        end else begin
          bht_q <= bht_d;
        end
      end
    end

  end else begin : gen_fpga_bht  // FPGA TARGETS

    // Read asynchronously, from the registered address of the fetch: a
    // single copy in distributed RAM, one word per row. Its second read
    // port serves the read-modify-write update, which rewrites a whole row.
    localparam int unsigned ROW_WORD_BITS = NR_COLUMNS * $bits(ariane_pkg::bht_t);

    ariane_pkg::bht_t [NR_COLUMNS-1:0] update_read_data, update_write_data;

    assign update_counter = update_read_data[update_column_index].saturation_counter;

    always_comb begin : update_row
      update_write_data = update_read_data;
      update_write_data[update_column_index].valid = 1'b1;
      update_write_data[update_column_index].saturation_counter = updated_counter;
    end

    AsyncThreePortRam #(
        .ADDR_WIDTH(ROW_INDEX_WIDTH),
        .DATA_DEPTH(NR_ROWS),
        .DATA_WIDTH(ROW_WORD_BITS)
    ) i_bht_ram (
        .Clk_CI     (clk_i),
        .WrEn_SI    (update_en),
        .WrAddr_DI  (update_row_index),
        .WrData_DI  (update_write_data),
        .RdAddr_DI_0(lookup_row_index),
        .RdAddr_DI_1(update_row_index),
        .RdData_DO_0(lookup_row),
        .RdData_DO_1(update_read_data)
    );
  end

endmodule
