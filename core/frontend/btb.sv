// Copyright 2018 - 2019 ETH Zurich and University of Bologna.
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
//   Yannick Casamatta, Thales
//
// Description: Branch target buffer
//
// Target address of the jalr instructions, NR_ROWS x NR_COLUMNS entries:
// one row per fetch block, one column per fragment (MIN_INSTR_WIDTH bits)
// of the block. The column is given by the PC bits just above the fragment
// alignment, the row by the bits above.
//
// Lookup: the row of the fetch block in flight is read, from the registered
// address of the fetch, and stored by frontend_bp_tables for the block,
// which gives each instruction the entry of its column.
//
// Update: on a mispredicted jalr, except in debug mode. The misprediction
// flushes the realigner in the same cycle: no row read before the update,
// nor in its cycle, is used, so the lookup needs no forwarding.
//
// Flip-flops on ASIC, distributed RAM on FPGA (flush_bp_i is not supported
// on FPGA).

module btb #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type btb_update_t = logic,
    parameter type btb_prediction_t = logic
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
    // Target of a mispredicted jalr, to update its entry - EXECUTE
    input btb_update_t update_i,
    // Row of the fetch block, one entry per column - BP_TABLES
    output btb_prediction_t [CVA6Cfg.BTBElmtPerFetchAddr-1:0] lookup_o
);
  // The PC bits below the fragment alignment are always zero
  localparam int unsigned INSTR_ALIGN_BITS = CVA6Cfg.FRAGMENT_OFFSET_BITS;
  localparam int unsigned NR_COLUMNS = CVA6Cfg.BTBElmtPerFetchAddr;
  localparam int unsigned NR_ROWS = CVA6Cfg.BTBEntries / NR_COLUMNS;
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

  btb_prediction_t update_write_data;
  assign update_write_data.valid = 1'b1;
  assign update_write_data.target_address = update_i.target_address;

  if (!CVA6Cfg.FpgaEn) begin : gen_asic_btb  // ASIC TARGET

    btb_prediction_t btb_d[NR_ROWS-1:0][NR_COLUMNS-1:0], btb_q[NR_ROWS-1:0][NR_COLUMNS-1:0];

    for (genvar column = 0; column < NR_COLUMNS; column++) begin : gen_read_column
      assign lookup_o[column] = btb_q[lookup_row_index][column];
    end

    always_comb begin : update_btb
      btb_d = btb_q;
      if (update_en) begin
        btb_d[update_row_index][update_column_index] = update_write_data;
      end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        for (int unsigned i = 0; i < NR_ROWS; i++) begin
          for (int unsigned j = 0; j < NR_COLUMNS; j++) begin
            btb_q[i][j] <= '0;
          end
        end
      end else begin
        // Invalidate every entry
        if (flush_bp_i) begin
          for (int unsigned i = 0; i < NR_ROWS; i++) begin
            for (int unsigned j = 0; j < NR_COLUMNS; j++) begin
              btb_q[i][j].valid <= 1'b0;
            end
          end
        end else begin
          btb_q <= btb_d;
        end
      end
    end

  end else begin : gen_fpga_btb  // FPGA TARGETS

    // Read asynchronously, from the registered address of the fetch. One
    // distributed RAM per column, indexed by row, so an update writes a
    // single entry.
    localparam int unsigned RAM_WORD_BITS = $bits(btb_prediction_t);

    for (genvar column = 0; column < NR_COLUMNS; column++) begin : gen_btb_ram
      AsyncDpRam #(
          .ADDR_WIDTH(ROW_INDEX_WIDTH),
          .DATA_DEPTH(NR_ROWS),
          .DATA_WIDTH(RAM_WORD_BITS)
      ) i_btb_ram (
          .Clk_CI   (clk_i),
          .WrEn_SI  (update_en && update_column_index == COLUMN_INDEX_WIDTH'(column)),
          .WrAddr_DI(update_row_index),
          .WrData_DI(update_write_data),
          .RdAddr_DI(lookup_row_index),
          .RdData_DO(lookup_o[column])
      );
    end
  end

endmodule
