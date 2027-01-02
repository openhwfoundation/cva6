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
// Date: 15.04.2017
// Description: Instruction decode, contains the logic for decode,
//              issue and read operands.

`include "utils_macros.svh"

module id_stage #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type branchpredict_sbe_t = logic,
    parameter type ypb_zcmt_req_t = logic,
    parameter type ypb_zcmt_rsp_t = logic,
    parameter type exception_t = logic,
    parameter type fetch_entry_t = logic,
    parameter type jvt_t = logic,
    parameter type irq_ctrl_t = logic,
    parameter type scoreboard_entry_t = logic,
    parameter type x_compressed_req_t = logic,
    parameter type x_compressed_resp_t = logic
) (
    // Subsystem Clock - SUBSYSTEM
    input logic clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input logic rst_ni,
    // Fetch flush request - CONTROLLER
    input logic flush_i,
    // Debug (async) request - SUBSYSTEM
    input logic debug_req_i,
    // Handshake's data between fetch and decode - FRONTEND
    input fetch_entry_t [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_i,
    // mcontrol6 execute match exception request - TRIGGER MODULE
    input logic [CVA6Cfg.XLEN-1:0] sdtrig_decoder_action_i[CVA6Cfg.NrIssuePorts],
    // Handshake's valid between fetch and decode - FRONTEND
    input logic [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_valid_i,
    // Handshake's ready between fetch and decode - FRONTEND
    output logic [CVA6Cfg.NrIssuePorts-1:0] fetch_entry_ready_o,
    // Handshake's data between decode and issue - ISSUE
    output scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0] issue_entry_o,
    output scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0] issue_entry_o_prev,
    // Instruction value - ISSUE
    output logic [CVA6Cfg.NrIssuePorts-1:0][31:0] orig_instr_o,
    // Instruction was compressed before CVXIF - RVFI
    output logic [CVA6Cfg.NrIssuePorts-1:0] was_compressed_o,
    // Handshake's valid between decode and issue - ISSUE
    output logic [CVA6Cfg.NrIssuePorts-1:0] issue_entry_valid_o,
    // Report if instruction is a control flow instruction - ISSUE
    output logic [CVA6Cfg.NrIssuePorts-1:0] is_ctrl_flow_o,
    // Handshake's acknowledge between decode and issue - ISSUE
    input logic [CVA6Cfg.NrIssuePorts-1:0] issue_instr_ack_i,
    output logic [CVA6Cfg.NrIssuePorts-1:0] rvfi_is_compressed_o,
    // Valid bit written in the issue slot, per fetch port - RVFI
    output logic [CVA6Cfg.NrIssuePorts-1:0] rvfi_decoded_valid_o,
    // Current privilege level - CSR_REGFILE
    input riscv::priv_lvl_t priv_lvl_i,
    // Current virtualization mode - CSR_REGFILE
    input logic v_i,
    // Floating point extension status - CSR_REGFILE
    input riscv::xs_t fs_i,
    // Floating point extension virtual status - CSR_REGFILE
    input riscv::xs_t vfs_i,
    // Floating point dynamic rounding mode - CSR_REGFILE
    input logic [2:0] frm_i,
    // Level sensitive (async) interrupts - SUBSYSTEM
    input logic [1:0] irq_i,
    // Interrupt control status - CSR_REGFILE
    input irq_ctrl_t irq_ctrl_i,
    // Is current mode debug ? - CSR_REGFILE
    input logic debug_mode_i,
    // Trap virtual memory - CSR_REGFILE
    input logic tvm_i,
    // Timeout wait - CSR_REGFILE
    input logic tw_i,
    // Virtual timeout wait - CSR_REGFILE
    input logic vtw_i,
    // Trap sret - CSR_REGFILE
    input logic tsr_i,
    // Hypervisor user mode - CSR_REGFILE
    input logic hu_i,
    // machine-mode cache block invalidate enable - CSR_REGFILE
    input riscv::cbie_t mcbie_i,
    // supervisor-mode cache block invalidate enable - CSR_REGFILE
    input riscv::cbie_t scbie_i,
    // hypervisor-mode cache block invalidate enable - CSR_REGFILE
    input riscv::cbie_t hcbie_i,
    // machine-mode clean/flush cache block invalidate enable - CSR_REGFILE
    input logic mcbcfe_i,
    // supervisor-mode clean/flush cache block invalidate enable - CSR_REGFILE
    input logic scbcfe_i,
    // hypervisor-mode clean/flush cache block invalidate enable - CSR_REGFILE
    input logic hcbcfe_i,
    // CVXIF Compressed interface
    input logic [CVA6Cfg.XLEN-1:0] hart_id_i,
    input logic compressed_ready_i,
    //JVT
    input jvt_t jvt_i,
    input x_compressed_resp_t compressed_resp_i,
    output logic compressed_valid_o,
    output x_compressed_req_t compressed_req_o,
    output ypb_zcmt_req_t ypb_zcmt_req_o,
    input ypb_zcmt_rsp_t ypb_zcmt_rsp_i


);


  // ID/ISSUE register stage
  typedef struct packed {
    logic              valid;
    scoreboard_entry_t sbe;
    logic [31:0]       orig_instr;
    logic              is_ctrl_flow;
    logic              was_compressed;
  } issue_struct_t;
  issue_struct_t [CVA6Cfg.NrIssuePorts-1:0] issue_n, issue_q;
  // Fetch port 0 was loaded into an issue slot this cycle. The macro decoder
  // (Zcmp, Zcmt) moves to its next micro-op on it.
  logic                                                           port0_taken;
  // stall required for ZCMP ZCMT CVXIF
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   stall_instr_fetch;

  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_control_flow_instr;
  scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0]                   decoded_instruction;
  scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0]                   decoder_instruction;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   decoded_instruction_valid;
  logic              [CVA6Cfg.NrIssuePorts-1:0][            31:0] orig_instr;

  // Compressed decoder signals
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_illegal_rvc;
  logic              [CVA6Cfg.NrIssuePorts-1:0][            31:0] instruction_rvc;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_compressed_rvc;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_zcmt_instr;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_macro_instr;

  // CVXIF compressed interface driver signals
  // Inputs
  logic                                                           is_illegal_cvxif_i;
  logic              [                    31:0]                   instruction_cvxif_i;
  logic                                                           is_compressed_cvxif_i;
  logic                                                           stall_macro_deco;
  // Outputs
  logic                                                           is_illegal_cvxif_o;
  logic              [                    31:0]                   instruction_cvxif_o;
  logic                                                           is_compressed_cvxif_o;

  // ZCMP decoder signals
  logic                                                           is_illegal_zcmp;
  logic              [                    31:0]                   instruction_zcmp;
  logic                                                           is_compressed_zcmp;
  logic                                                           stall_macro_deco_zcmp;
  logic                                                           is_last_macro_instr;
  logic                                                           is_double_rd_macro_instr;
  logic                                                           is_macro_instr_atomic;

  // ZCMT decoder signals
  logic                                                           is_illegal_zcmt;
  logic              [                    31:0]                   instruction_zcmt;
  logic                                                           is_compressed_zcmt;
  logic                                                           stall_macro_deco_zcmt;
  logic              [        CVA6Cfg.XLEN-1:0]                   jump_address;

  // Decoder signals
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_illegal_deco;
  logic              [CVA6Cfg.NrIssuePorts-1:0][            31:0] instruction_deco;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_compressed_deco;

  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_long;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_illegal_long;
  logic              [CVA6Cfg.NrIssuePorts-1:0][            31:0] instruction_long;
  logic              [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.XLEN-1:0] imm_long;
  logic              [CVA6Cfg.NrIssuePorts-1:0]                   is_illegal_dec;
  logic              [CVA6Cfg.NrIssuePorts-1:0][            31:0] instruction_dec;


  if (CVA6Cfg.RVC) begin
    // ---------------------------------------------------------
    // 1. Check if they are compressed and expand in case they are
    // ---------------------------------------------------------
    for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin
      compressed_decoder #(
          .CVA6Cfg(CVA6Cfg)
      ) compressed_decoder_i (
          .instr_i         (fetch_entry_i[i].instruction[31:0]),
          .instr_o         (instruction_rvc[i]),
          .illegal_instr_o (is_illegal_rvc[i]),
          .is_compressed_o (is_compressed_rvc[i]),
          .is_macro_instr_o(is_macro_instr[i]),
          .is_zcmt_instr_o (is_zcmt_instr[i])
      );
    end

    if (CVA6Cfg.SuperscalarEn) begin
      assign stall_instr_fetch[1] = is_illegal_rvc[1] || is_macro_instr[1] || is_zcmt_instr[1];
    end

    if (CVA6Cfg.RVZCMP) begin
      macro_decoder #(
          .CVA6Cfg(CVA6Cfg)
      ) macro_decoder_i (
          .instr_i                   (instruction_rvc[0]),
          .is_macro_instr_i          (is_macro_instr[0]),
          .clk_i                     (clk_i),
          .rst_ni                    (rst_ni),
          .flush_i                   (flush_i),
          .instr_o                   (instruction_zcmp),
          .illegal_instr_i           (is_illegal_rvc[0]),
          .is_compressed_i           (is_compressed_rvc[0]),
          .issue_ack_i               (port0_taken),
          .illegal_instr_o           (is_illegal_zcmp),
          .is_compressed_o           (is_compressed_zcmp),
          .fetch_stall_o             (stall_macro_deco_zcmp),
          .is_last_macro_instr_o     (is_last_macro_instr),
          .is_macro_instr_atomic_o   (is_macro_instr_atomic),
          .is_double_rd_macro_instr_o(is_double_rd_macro_instr)
      );
    end else begin
      assign instruction_zcmp         = instruction_rvc;
      assign is_illegal_zcmp          = is_illegal_rvc;
      assign is_compressed_zcmp       = is_compressed_rvc;
      assign stall_macro_deco_zcmp    = '0;
      assign is_last_macro_instr      = '0;
      assign is_double_rd_macro_instr = '0;
      assign is_macro_instr_atomic    = '0;
    end

    if (CVA6Cfg.RVZCMT) begin
      zcmt_decoder #(
          .CVA6Cfg(CVA6Cfg),
          .ypb_zcmt_req_t(ypb_zcmt_req_t),
          .ypb_zcmt_rsp_t(ypb_zcmt_rsp_t),
          .jvt_t(jvt_t),
          .branchpredict_sbe_t(branchpredict_sbe_t)
      ) zcmt_decoder_i (
          .instr_i        (instruction_rvc[0]),
          .pc_i           (fetch_entry_i[0].address),
          .is_zcmt_instr_i(is_zcmt_instr[0]),
          .clk_i          (clk_i),
          .rst_ni         (rst_ni),
          .flush_i        (flush_i),
          .instr_o        (instruction_zcmt),
          .illegal_instr_i(is_illegal_rvc[0]),
          .is_compressed_i(is_compressed_rvc[0]),
          .illegal_instr_o(is_illegal_zcmt),
          .is_compressed_o(is_compressed_zcmt),
          .fetch_stall_o  (stall_macro_deco_zcmt),
          .jvt_i          (jvt_i),
          .ypb_zcmt_req_o (ypb_zcmt_req_o),
          .ypb_zcmt_rsp_i (ypb_zcmt_rsp_i),
          .jump_address_o (jump_address)
      );
    end else begin
      assign instruction_zcmt      = instruction_rvc;
      assign is_illegal_zcmt       = is_illegal_rvc;
      assign is_compressed_zcmt    = is_compressed_rvc;
      assign stall_macro_deco_zcmt = '0;
      assign ypb_zcmt_req_o        = '0;
      assign jump_address          = '0;
    end

    if (CVA6Cfg.RVZCMT) begin
      assign instruction_cvxif_i = is_zcmt_instr[0] ? instruction_zcmt : instruction_zcmp;
      assign is_illegal_cvxif_i = is_zcmt_instr[0] ? is_illegal_zcmt : is_illegal_zcmp;
      assign is_compressed_cvxif_i = is_zcmt_instr[0] ? is_compressed_zcmt : is_compressed_zcmp;
      assign stall_macro_deco = is_zcmt_instr[0] ? stall_macro_deco_zcmt : stall_macro_deco_zcmp;
    end else begin  // Do not instantiate the mux which is not optimized cross-boundaries
      assign instruction_cvxif_i = instruction_zcmp;
      assign is_illegal_cvxif_i = is_illegal_zcmp;
      assign is_compressed_cvxif_i = is_compressed_zcmp;
      assign stall_macro_deco = stall_macro_deco_zcmp;
    end

    if (CVA6Cfg.CvxifEn) begin
      cvxif_compressed_if_driver #(
          .CVA6Cfg(CVA6Cfg),
          .x_compressed_req_t(x_compressed_req_t),
          .x_compressed_resp_t(x_compressed_resp_t)
      ) i_cvxif_compressed_if_driver_i (
          .clk_i             (clk_i),
          .rst_ni            (rst_ni),
          .flush_i           (flush_i),
          .hart_id_i         (hart_id_i),
          .is_compressed_i   (is_compressed_cvxif_i),
          .is_illegal_i      (is_illegal_cvxif_i),
          .instruction_i     (instruction_cvxif_i),
          .is_compressed_o   (is_compressed_cvxif_o),
          .is_illegal_o      (is_illegal_cvxif_o),
          .instruction_o     (instruction_cvxif_o),
          .stall_i           (stall_macro_deco),
          .stall_o           (stall_instr_fetch[0]),
          .compressed_ready_i(compressed_ready_i),
          .compressed_resp_i (compressed_resp_i),
          .compressed_valid_o(compressed_valid_o),
          .compressed_req_o  (compressed_req_o)
      );
    end else begin
      assign stall_instr_fetch[0] = stall_macro_deco;
    end
  end else begin
    // Without C there is no compressed, macro (Zcmp) or table jump (Zcmt)
    // instruction to expand, and no compressed request for the coprocessor:
    // every signal the RVC branch drives is tied to its idle value.
    for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin
      assign is_illegal_rvc[i] = 1'b0;
      assign instruction_rvc[i] = fetch_entry_i[i].instruction[31:0];
      assign is_compressed_rvc[i] = 1'b0;
      assign stall_instr_fetch[i] = 1'b0;
      assign is_macro_instr[i] = 1'b0;
      assign is_zcmt_instr[i] = 1'b0;
    end
    assign instruction_zcmp = instruction_rvc[0];
    assign is_illegal_zcmp = is_illegal_rvc[0];
    assign is_compressed_zcmp = is_compressed_rvc[0];
    assign stall_macro_deco_zcmp = 1'b0;
    assign is_last_macro_instr = 1'b0;
    assign is_double_rd_macro_instr = 1'b0;
    assign is_macro_instr_atomic = 1'b0;
    assign instruction_zcmt = instruction_rvc[0];
    assign is_illegal_zcmt = is_illegal_rvc[0];
    assign is_compressed_zcmt = is_compressed_rvc[0];
    assign stall_macro_deco_zcmt = 1'b0;
    assign jump_address = '0;
    assign instruction_cvxif_i = instruction_rvc[0];
    assign is_illegal_cvxif_i = is_illegal_rvc[0];
    assign is_compressed_cvxif_i = is_compressed_rvc[0];
    assign stall_macro_deco = 1'b0;
    assign instruction_cvxif_o = instruction_rvc[0];
    assign is_illegal_cvxif_o = is_illegal_rvc[0];
    assign is_compressed_cvxif_o = is_compressed_rvc[0];
    assign ypb_zcmt_req_o = '0;
    assign compressed_valid_o = 1'b0;
    assign compressed_req_o = '0;
  end

  // ---------------------------------------------------------
  // 2. Decode and emit instruction to issue stage
  // ---------------------------------------------------------

  always_comb begin
    // No CVXIF, No ZCMP, No ZCMT => Connect directly compressed decoder to decoder if C extension enabled, otherwise to fetch entry
    is_illegal_deco    = CVA6Cfg.RVC ? is_illegal_rvc : '0;
    instruction_deco[0]   = CVA6Cfg.RVC ? instruction_rvc[0] : fetch_entry_i[0].instruction[31:0];
    is_compressed_deco = CVA6Cfg.RVC ? is_compressed_rvc : '0;
    if (CVA6Cfg.SuperscalarEn) begin
      instruction_deco[CVA6Cfg.NrIssuePorts-1] = CVA6Cfg.RVC ? instruction_rvc[CVA6Cfg.NrIssuePorts-1] : fetch_entry_i[CVA6Cfg.NrIssuePorts-1].instruction[31:0];
    end

    if (CVA6Cfg.RVC) begin
      if (CVA6Cfg.CvxifEn) begin
        is_illegal_deco[0]    = is_illegal_cvxif_o;
        instruction_deco[0]   = instruction_cvxif_o;
        is_compressed_deco[0] = is_compressed_cvxif_o;
      end else if (CVA6Cfg.RVZCMP || CVA6Cfg.RVZCMT) begin
        is_illegal_deco[0]    = is_illegal_cvxif_i;
        instruction_deco[0]   = instruction_cvxif_i;
        is_compressed_deco[0] = is_compressed_cvxif_i;
      end
    end
  end

  assign rvfi_is_compressed_o = is_compressed_rvc;
  assign rvfi_decoded_valid_o = decoded_instruction_valid;

  // A custom instruction longer than 32 bits replaces the output of the
  // compressed, macro and coprocessor decoders
  for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin : gen_long_decoder
    if (CVA6Cfg.CustomInstrWidth > 32) begin : gen_long
      custom_long_decoder #(
          .CVA6Cfg(CVA6Cfg)
      ) custom_long_decoder_i (
          .instr_i      (fetch_entry_i[i].instruction),
          .fragsize_m1_i(fetch_entry_i[i].fragsize_m1),
          .valid_o      (is_long[i]),
          .illegal_o    (is_illegal_long[i]),
          .instr_o      (instruction_long[i]),
          .imm_o        (imm_long[i])
      );
    end else begin : gen_no_long
      assign is_long[i] = 1'b0;
      assign is_illegal_long[i] = 1'b0;
      assign instruction_long[i] = '0;
      assign imm_long[i] = '0;
    end
    assign instruction_dec[i] = is_long[i] ? instruction_long[i] : instruction_deco[i];
    assign is_illegal_dec[i]  = is_long[i] ? is_illegal_long[i] : is_illegal_deco[i];
  end

  for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin
    decoder #(
        .CVA6Cfg(CVA6Cfg),
        .branchpredict_sbe_t(branchpredict_sbe_t),
        .exception_t(exception_t),
        .irq_ctrl_t(irq_ctrl_t),
        .scoreboard_entry_t(scoreboard_entry_t)
    ) decoder_i (
        .debug_req_i,
        .irq_ctrl_i,
        .irq_i,
        .pc_i                      (fetch_entry_i[i].address),
        .is_compressed_i           (is_compressed_deco[i]),
        .is_macro_instr_i          (is_macro_instr[i]),
        .is_zcmt_i                 (is_zcmt_instr[i]),
        .is_last_macro_instr_i     (is_last_macro_instr),
        .is_double_rd_macro_instr_i(is_double_rd_macro_instr),
        .is_macro_instr_atomic_i   ((i == 0) && is_macro_instr_atomic),
        .jump_address_i            (jump_address),
        .is_illegal_i              (is_illegal_dec[i]),
        .instruction_i             (instruction_dec[i]),
        .is_long_i                 (is_long[i]),
        .long_instr_i              (64'(fetch_entry_i[i].instruction)),
        .long_imm_i                (imm_long[i]),
        .compressed_instr_i        (fetch_entry_i[i].instruction[15:0]),
        .branch_predict_i          (fetch_entry_i[i].branch_predict),
        .ex_i                      (fetch_entry_i[i].ex),
        .sdtrig_decoder_action_i   (sdtrig_decoder_action_i[i]),
        .priv_lvl_i                (priv_lvl_i),
        .v_i                       (v_i),
        .debug_mode_i              (debug_mode_i),
        .fs_i,
        .vfs_i,
        .frm_i,
        .tvm_i,
        .tw_i,
        .vtw_i,
        .tsr_i,
        .hu_i,
        .mcbie_i,
        .scbie_i,
        .hcbie_i,
        .mcbcfe_i,
        .scbcfe_i,
        .hcbcfe_i,
        .instruction_o             (decoder_instruction[i]),
        .orig_instr_o              (orig_instr[i]),
        .is_control_flow_instr_o   (is_control_flow_instr[i])
    );

    // The size in memory comes from the frontend: a compressed instruction
    // the decoders expanded, e.g. through CVXIF, still occupies its fragments
    always_comb begin
      decoded_instruction[i] = decoder_instruction[i];
      decoded_instruction[i].fragsize_m1 = fetch_entry_i[i].fragsize_m1;
    end
  end

  // ------------------
  // 3. Pipeline Register
  // ------------------
  for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin
    assign issue_entry_o[i] = issue_q[i].sbe;
    assign issue_entry_o_prev[i] = CVA6Cfg.FpgaAlteraEn ? issue_n[i].sbe : '0;
    assign issue_entry_valid_o[i] = issue_q[i].valid;
    assign is_ctrl_flow_o[i] = issue_q[i].is_ctrl_flow;
    assign orig_instr_o[i] = issue_q[i].orig_instr;
    assign was_compressed_o[i] = issue_q[i].was_compressed;
  end

  if (CVA6Cfg.SuperscalarEn) begin
    always_comb begin
      issue_n = issue_q;
      fetch_entry_ready_o = '0;
      port0_taken = 1'b0;
      // instruction is not valid if we stall due to ZCMT or CVXIF
      decoded_instruction_valid[0] = (CVA6Cfg.RVZCMT && is_zcmt_instr[0] && stall_macro_deco_zcmt) ||
                                     (CVA6Cfg.CvxifEn && is_illegal_cvxif_i && ~stall_macro_deco) && stall_instr_fetch[0]
                                     ? 1'b0 : 1'b1;
      // Instruction on port 1 are always valid. It is either 32bits or legal 16bits.
      decoded_instruction_valid[1] = ~stall_instr_fetch[1];

      // Clear the valid flag if issue has acknowledged the instruction
      if (issue_instr_ack_i[0]) begin
        issue_n[0].valid = 1'b0;
      end
      if (issue_instr_ack_i[1]) begin
        issue_n[1].valid = 1'b0;
      end

      if (!issue_n[0].valid) begin
        if (issue_n[1].valid) begin
          issue_n[0] = issue_n[1];
          issue_n[1].valid = 1'b0;
        end else if (fetch_entry_valid_i[0]) begin
          fetch_entry_ready_o[0] = ~stall_instr_fetch[0];
          port0_taken = 1'b1;
          issue_n[0] = '{
              decoded_instruction_valid[0],
              decoded_instruction[0],
              orig_instr[0],
              is_control_flow_instr[0],
              is_compressed_rvc[0]
          };
        end
      end

      if (!issue_n[1].valid) begin
        if (port0_taken) begin
          if (fetch_entry_valid_i[1] && fetch_entry_ready_o[0]) begin
            fetch_entry_ready_o[1] = ~stall_instr_fetch[1];
            issue_n[1] = '{
                decoded_instruction_valid[1],
                decoded_instruction[1],
                orig_instr[1],
                is_control_flow_instr[1],
                is_compressed_rvc[1]
            };
          end
        end else if (fetch_entry_valid_i[0]) begin
          // Slot 0 did not take fetch port 0 this cycle, so slot 1 takes it.
          // port0_taken is used rather than the ready of port 0, which stays low
          // during a Zcmp or Zcmt expansion.
          fetch_entry_ready_o[0] = ~stall_instr_fetch[0];
          port0_taken = 1'b1;
          issue_n[1] = '{
              decoded_instruction_valid[0],
              decoded_instruction[0],
              orig_instr[0],
              is_control_flow_instr[0],
              is_compressed_rvc[0]
          };
        end
      end

      if (flush_i) begin
        issue_n[0].valid = 1'b0;
        issue_n[1].valid = 1'b0;
        port0_taken = 1'b0;
      end
    end
  end else begin
    always_comb begin
      issue_n = issue_q;
      fetch_entry_ready_o = '0;
      port0_taken = 1'b0;
      // instruction is not valid if we stall due to ZCMT or CVXIF
      decoded_instruction_valid[0] = (CVA6Cfg.RVZCMT && is_zcmt_instr[0] && stall_macro_deco_zcmt) ||
                                     (CVA6Cfg.CvxifEn && is_illegal_cvxif_i && ~stall_macro_deco && stall_instr_fetch[0])
                                     ? 1'b0 : 1'b1;
      // Clear the valid flag if issue has acknowledged the instruction
      if (issue_instr_ack_i[0]) issue_n[0].valid = 1'b0;

      // if we have a space in the register and the fetch is valid, go get it
      // or the issue stage is currently acknowledging an instruction, which means that we will have space
      // for a new instruction
      if (!issue_n[0].valid && fetch_entry_valid_i[0]) begin
        fetch_entry_ready_o[0] = ~stall_instr_fetch[0];
        port0_taken = 1'b1;
        issue_n[0] = '{
            decoded_instruction_valid[0],
            decoded_instruction[0],
            orig_instr[0],
            is_control_flow_instr[0],
            is_compressed_rvc[0]
        };
      end

      // invalidate the pipeline register on a flush
      if (flush_i) begin
        issue_n[0].valid = 1'b0;
        port0_taken = 1'b0;
      end
    end
  end
  // -------------------------
  // Registers (ID <-> Issue)
  // -------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      issue_q <= '0;
    end else begin
      issue_q <= issue_n;
    end
  end

  // pragma translate_off
  // The decode flags of an instruction handed to issue, and the compressed
  // request to the coprocessor, are known, with or without RVC.
  for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin : gen_issue_entry_known
    issue_entry_flags_known :
    assert property (@(posedge clk_i) disable iff (!rst_ni) issue_entry_valid_o[i] |-> !$isunknown(
        {
          issue_entry_o[i].is_compressed,
          issue_entry_o[i].is_macro_instr,
          issue_entry_o[i].is_last_macro_instr,
          issue_entry_o[i].is_double_rd_macro_instr,
          issue_entry_o[i].is_zcmt
        }
    ))
    else `ASSERT_ERROR("[id_stage] decode flags of an issued instruction are unknown");
  end
  if (CVA6Cfg.CvxifEn) begin : gen_compressed_valid_known
    compressed_valid_known :
    assert property (@(posedge clk_i) disable iff (!rst_ni) !$isunknown(compressed_valid_o))
    else `ASSERT_ERROR("[id_stage] compressed_valid_o is unknown");
  end
  // The frontend and the long decoder agree on the size of an instruction:
  // it is decoded as long exactly when the realigner sized it above 32 bits.
  if (CVA6Cfg.CustomInstrWidth > 32) begin : gen_long_size_agrees
    for (genvar i = 0; i < CVA6Cfg.NrIssuePorts; i++) begin : gen_port
      logic [3:0] size_bytes;
      assign size_bytes = 4'(ariane_pkg::instr_bytes(CVA6Cfg, 32'(fetch_entry_i[i].fragsize_m1)));
      long_size_agrees :
      assert property (@(posedge clk_i) disable iff (!rst_ni)
          fetch_entry_valid_i[i] |-> is_long[i] == (size_bytes > 4))
      else `ASSERT_ERROR("[id_stage] the long decoder and the realigner disagree on a size");
    end
  end
  // pragma translate_on

endmodule
