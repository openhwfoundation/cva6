// Copyright 2018 ETH Zurich and University of Bologna.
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
//   Florian Zaruba, ETH Zurich - Original code from frontend.sv
//
// Description: Prediction tables of the frontend (BHT, BTB) and row store
//
// Holds the BHT (bht, or bht2lvl with BPType = PH_BHT) and the BTB; a table
// without entries is not built and reads as empty. Each table reads one row
// per fetch block, one entry per column (the instruction slots of the
// block), from lookup_addr_i, the registered address of the block in flight.
//
// Row store: INSTR_REALIGN_SLOTS slots, indexed like the slots of the
// realigner by the block address bits just above the fetch block alignment.
// A slot is written when the realigner accepts a block (push_valid_i), with
// the row read in that cycle: the block pushed is the block in flight. The
// realigner holds at most INSTR_REALIGN_BLOCKS consecutive fetch blocks
// (every break of sequence flushes it), so the blocks held have distinct
// slots and a slot is overwritten only after its block has left: the slots
// need no valid bit. Each port reads the entry of its column in the slot of
// its address; an instruction spanning two blocks takes the entry of the
// block it starts in.
//
// Update: a resolved conditional branch updates the BHT and, with the same
// value, the stored entries of the same BHT row index, so that the row store
// stays equal to the BHT; a row pushed in the cycle of the update already
// includes it and wins. Only a mispredicted jalr updates the BTB (returns
// use the RAS); the misprediction flushes the realigner, so no stored BTB
// row needs the update.

module frontend_bp_tables
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type bp_resolve_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Empty the BHT and the BTB - CONTROLLER
    input logic flush_bp_i,
    // Debug mode: the BHT and the BTB are not updated - CSR_REGFILE
    input logic debug_mode_i,
    // Address of the fetch block in flight, whose row is read - FETCH
    input logic [CVA6Cfg.VLEN-1:0] lookup_addr_i,
    // The realigner accepts a fetch block this cycle - FRONTEND
    input logic push_valid_i,
    // Address of the fetch block accepted - FETCH
    input logic [CVA6Cfg.VLEN-1:0] push_addr_i,
    // Instruction is complete - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] valid_i,
    // Address of each realigned instruction - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] addr_i,
    // BHT entry of each realigned instruction - BP
    output ariane_pkg::bht_prediction_t [CVA6Cfg.NrInstrRealignPort-1:0] bht_o,
    // The BTB entry of each realigned instruction is valid - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] btb_valid_o,
    // Target of the BTB entry of each realigned instruction - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] btb_target_o,
    // Resolved control flow instruction - EX_STAGE
    input bp_resolve_t resolved_branch_i
);

  localparam int unsigned NR_COLUMNS = CVA6Cfg.MAX_INSTR_PER_FETCH;
  localparam int unsigned COLUMN_OFFSET_BITS = $clog2(CVA6Cfg.MIN_INSTR_WIDTH / 8);
  localparam int unsigned COLUMN_BITS = CVA6Cfg.FETCH_ALIGN_BITS - COLUMN_OFFSET_BITS;
  localparam int unsigned COLUMN_INDEX_WIDTH = COLUMN_BITS > 0 ? COLUMN_BITS : 1;
  // Slots of the row store: the slots of the realigner
  localparam int unsigned NR_SLOTS = CVA6Cfg.INSTR_REALIGN_SLOTS;
  localparam int unsigned SLOT_BITS = $clog2(NR_SLOTS);

  localparam type bht_update_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] pc;     // update at PC
    logic                    taken;
  };

  localparam type btb_prediction_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] target_address;
  };

  localparam type btb_update_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] pc;              // update at PC
    logic [CVA6Cfg.VLEN-1:0] target_address;
  };

  // Rows of the fetch block in flight
  bht_prediction_t [CVA6Cfg.BHTElmtPerFetchAddr-1:0] bht_row;
  btb_prediction_t [CVA6Cfg.BTBElmtPerFetchAddr-1:0] btb_row;
  // The BHT updates the entry of the resolved branch, and its new prediction
  logic bht_update_valid, bht_update_taken;

  // Slot written by the block accepted, slot and column read by each
  // realigned instruction
  logic [NR_SLOTS-1:0] push_slot;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][SLOT_BITS-1:0] port_slot;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][COLUMN_INDEX_WIDTH-1:0] port_column;

  always_comb begin
    push_slot = '0;
    if (push_valid_i) push_slot[push_addr_i[CVA6Cfg.FETCH_ALIGN_BITS+:SLOT_BITS]] = 1'b1;
  end

  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_port_index
    assign port_slot[i] = addr_i[i][CVA6Cfg.FETCH_ALIGN_BITS+:SLOT_BITS];
    // Column = instruction offset within the fetch block. With a single-column
    // fetch (COLUMN_BITS == 0) it is always 0, and the shift would overflow
    // its own width, so it is only elaborated when it is meaningful.
    if (COLUMN_BITS > 0) begin : gen_port_column
      assign port_column[i] = COLUMN_INDEX_WIDTH'(
          addr_i[i][CVA6Cfg.FETCH_ALIGN_BITS-1:0] >> COLUMN_OFFSET_BITS
      );
    end else begin : gen_port_column_zero
      assign port_column[i] = '0;
    end
  end

  // --------------------
  // Update
  // --------------------
  bht_update_t bht_update;
  btb_update_t btb_update;

  assign bht_update.valid = resolved_branch_i.valid
                                & (resolved_branch_i.cf_type == ariane_pkg::Branch);
  assign bht_update.pc = resolved_branch_i.pc;
  assign bht_update.taken = resolved_branch_i.is_taken;
  // Only a mispredicted jalr updates the BTB: returns are predicted by the
  // RAS
  assign btb_update.valid = resolved_branch_i.is_mispredict
                                & (resolved_branch_i.cf_type == ariane_pkg::JumpR);
  assign btb_update.pc = resolved_branch_i.pc;
  assign btb_update.target_address = resolved_branch_i.target_address;

  // --------------------
  // Tables
  // --------------------
  if (CVA6Cfg.BTBEntries == 0) begin : gen_no_btb
    assign btb_row = '0;
  end else begin : gen_btb
    btb #(
        .CVA6Cfg   (CVA6Cfg),
        .btb_update_t(btb_update_t),
        .btb_prediction_t(btb_prediction_t)
    ) i_btb (
        .clk_i,
        .rst_ni,
        .flush_bp_i   (flush_bp_i),
        .debug_mode_i (debug_mode_i),
        .lookup_addr_i(lookup_addr_i),
        .update_i     (btb_update),
        .lookup_o     (btb_row)
    );
  end

  if (CVA6Cfg.BHTEntries == 0) begin : gen_no_bht
    assign bht_row = '0;
    assign bht_update_valid = 1'b0;
    assign bht_update_taken = 1'b0;
  end else if (CVA6Cfg.BPType == config_pkg::PH_BHT) begin : gen_bht2lvl
    bht2lvl #(
        .CVA6Cfg     (CVA6Cfg),
        .bht_update_t(bht_update_t)
    ) i_bht (
        .clk_i,
        .rst_ni,
        .flush_bp_i    (flush_bp_i),
        .lookup_addr_i (lookup_addr_i),
        .update_i      (bht_update),
        .lookup_o      (bht_row),
        .update_valid_o(bht_update_valid),
        .update_taken_o(bht_update_taken)
    );
  end else begin : gen_bht
    bht #(
        .CVA6Cfg   (CVA6Cfg),
        .bht_update_t(bht_update_t)
    ) i_bht (
        .clk_i,
        .rst_ni,
        .flush_bp_i    (flush_bp_i),
        .debug_mode_i  (debug_mode_i),
        .lookup_addr_i (lookup_addr_i),
        .update_i      (bht_update),
        .lookup_o      (bht_row),
        .update_valid_o(bht_update_valid),
        .update_taken_o(bht_update_taken)
    );
  end

  // --------------------
  // Row store
  // --------------------
  // BHT rows, with the BHT row index of each: an update of the BHT writes
  // its new prediction into the entry of its column in every stored row of
  // the same index
  if (CVA6Cfg.BHTEntries != 0) begin : gen_bht_store
    localparam int unsigned ROW_BITS = CVA6Cfg.BHTEntries > NR_COLUMNS ? $clog2(
        CVA6Cfg.BHTEntries / NR_COLUMNS
    ) : 0;

    bht_prediction_t [NR_SLOTS-1:0][NR_COLUMNS-1:0] slot_bht_q;
    // The update hits the row of each slot, and the column of each entry
    logic [NR_SLOTS-1:0] update_row_hit;
    logic [NR_COLUMNS-1:0] update_column_hit;

    // The low bits of the row index are those of the slot: only the bits
    // above are stored
    localparam int unsigned LOW_ROW_BITS = ROW_BITS < SLOT_BITS ? ROW_BITS : SLOT_BITS;
    localparam int unsigned HIGH_ROW_BITS = ROW_BITS - LOW_ROW_BITS;

    if (HIGH_ROW_BITS > 0) begin : gen_slot_row
      logic [NR_SLOTS-1:0][HIGH_ROW_BITS-1:0] slot_row_q;
      always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
          slot_row_q <= '0;
        end else begin
          for (int unsigned s = 0; s < NR_SLOTS; s++) begin
            if (push_slot[s]) begin
              slot_row_q[s] <= push_addr_i[CVA6Cfg.FETCH_ALIGN_BITS+SLOT_BITS+:HIGH_ROW_BITS];
            end
          end
        end
      end
      for (genvar s = 0; s < NR_SLOTS; s++) begin : gen_row_hit
        assign update_row_hit[s] =
            resolved_branch_i.pc[CVA6Cfg.FETCH_ALIGN_BITS+:SLOT_BITS] == SLOT_BITS'(s) &&
            slot_row_q[s] == resolved_branch_i.pc[CVA6Cfg.FETCH_ALIGN_BITS+SLOT_BITS+:HIGH_ROW_BITS];
      end
    end else if (LOW_ROW_BITS > 0) begin : gen_slot_low_row
      for (genvar s = 0; s < NR_SLOTS; s++) begin : gen_row_hit
        assign update_row_hit[s] =
            resolved_branch_i.pc[CVA6Cfg.FETCH_ALIGN_BITS+:LOW_ROW_BITS] == LOW_ROW_BITS'(s);
      end
    end else begin : gen_single_row
      assign update_row_hit = '1;
    end

    for (genvar k = 0; k < NR_COLUMNS; k++) begin : gen_column_hit
      assign update_column_hit[k] =
          (resolved_branch_i.pc[CVA6Cfg.FETCH_ALIGN_BITS-1:0] >> COLUMN_OFFSET_BITS) == k;
    end

    // A row pushed in the cycle of an update already includes it (bht and
    // bht2lvl forward the update to the lookup): the push wins
    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        slot_bht_q <= '0;
      end else begin
        for (int unsigned s = 0; s < NR_SLOTS; s++) begin
          if (push_slot[s]) begin
            slot_bht_q[s] <= bht_row;
          end else if (bht_update_valid && update_row_hit[s]) begin
            for (int unsigned k = 0; k < NR_COLUMNS; k++) begin
              if (update_column_hit[k]) begin
                slot_bht_q[s][k].valid <= 1'b1;
                slot_bht_q[s][k].taken <= bht_update_taken;
              end
            end
          end
        end
      end
    end

    for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_bht_port
      assign bht_o[i] = slot_bht_q[port_slot[i]][port_column[i]];
    end
  end else begin : gen_no_bht_store
    assign bht_o = '0;
  end

  // BTB rows. The BTB is updated on a mispredicted jalr only, which flushes
  // the realigner: the stored rows of the blocks held need no update.
  if (CVA6Cfg.BTBEntries != 0) begin : gen_btb_store
    btb_prediction_t [NR_SLOTS-1:0][NR_COLUMNS-1:0] slot_btb_q;

    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        slot_btb_q <= '0;
      end else begin
        for (int unsigned s = 0; s < NR_SLOTS; s++) begin
          if (push_slot[s]) slot_btb_q[s] <= btb_row;
        end
      end
    end

    for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_btb_port
      assign btb_valid_o[i]  = slot_btb_q[port_slot[i]][port_column[i]].valid;
      assign btb_target_o[i] = slot_btb_q[port_slot[i]][port_column[i]].target_address;
    end
  end else begin : gen_no_btb_store
    assign btb_valid_o  = '0;
    assign btb_target_o = '0;
  end

  // pragma translate_off
  // One row entry per column of a fetch block
  initial begin
    assert (CVA6Cfg.BHTElmtPerFetchAddr == NR_COLUMNS && CVA6Cfg.BTBElmtPerFetchAddr == NR_COLUMNS)
    else $fatal(1, "[frontend_bp_tables] the rows must have one column per fragment of a block");
  end

  // Each realigned instruction reads the slot of the block it starts in:
  // the block address written into the slot equals its own. Block address
  // of each slot, kept for this check only.
  logic [NR_SLOTS-1:0][CVA6Cfg.VLEN-CVA6Cfg.FETCH_ALIGN_BITS-1:0] check_slot_addr_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      check_slot_addr_q <= '0;
    end else begin
      for (int unsigned s = 0; s < NR_SLOTS; s++) begin
        if (push_slot[s])
          check_slot_addr_q[s] <= push_addr_i[CVA6Cfg.VLEN-1:CVA6Cfg.FETCH_ALIGN_BITS];
      end
    end
  end

  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_check_slot
    slot_holds_block :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        valid_i[i] |->
        check_slot_addr_q[port_slot[i]] == addr_i[i][CVA6Cfg.VLEN-1:CVA6Cfg.FETCH_ALIGN_BITS])
    else $error("[frontend_bp_tables] port %0d reads the row of another block", i);
  end
  // pragma translate_on

endmodule
