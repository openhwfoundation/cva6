// Copyright 2026 Thales DIS France SAS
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
// Description: Decoder of the custom instructions longer than 32 bits
//
// Rewrites a custom instruction of the 48-bit or 64-bit length encoding
// (up to CustomInstrWidth) as addi rd, rs1, 0; the decoder takes imm_o as
// its I-type immediate. One instance per issue port, in id_stage. A format
// is decoded only when the frontend gave the instruction its size.
//
// 48-bit format, with RVC only, bits [5:0] = 011111 (rs1 is rd, or x0):
//   [6]     0: addi32 rd, rd, imm32    1: li32 rd, imm32 (rs1 = x0)
//   [11:7]  rd
//   [15:12] reserved, zero
//   [47:16] imm32
// Without C, instructions are 32-bit aligned and the frontend sizes such a
// word as 32 bits: it is a 32-bit instruction for the decoder, illegal
// unless a coprocessor accepts it.
//
// 64-bit format, bits [6:0] = 0111111:
//   [11:7]  rd
//   [14:12] 000: addi32 rd, rs1, imm32, others reserved
//   [19:15] rs1
//   [31:20] reserved, zero
//   [63:32] imm32
//
// A reserved encoding is illegal. Other instructions pass through, valid_o
// low.

module custom_long_decoder #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Instruction as fetched, MAX_INSTR_WIDTH bits - FRONTEND
    input logic [CVA6Cfg.MAX_INSTR_WIDTH-1:0] instr_i,
    // Its size in fragments minus one, from the realigner - FRONTEND
    input logic [CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] fragsize_m1_i,
    // The instruction is a custom long instruction - DECODER
    output logic valid_o,
    // A long instruction with a reserved encoding - DECODER
    output logic illegal_o,
    // 32-bit instruction executing it - DECODER
    output logic [31:0] instr_o,
    // Its immediate, sign-extended to XLEN - DECODER
    output logic [CVA6Cfg.XLEN-1:0] imm_o
);

  logic [63:0] instr;
  logic [4:0] rd, rs1;
  logic [31:0] imm32;
  logic [ 3:0] size_bytes;

  assign instr = 64'(instr_i);
  assign size_bytes = 4'(ariane_pkg::instr_bytes(CVA6Cfg, 32'(fragsize_m1_i)));

  always_comb begin
    valid_o   = 1'b0;
    illegal_o = 1'b0;
    rd        = instr[11:7];
    rs1       = '0;
    imm32     = '0;

    if (CVA6Cfg.CustomInstrWidth >= 48 && size_bytes == 6 && instr[5:0] == 6'b011111) begin
      valid_o = 1'b1;
      rs1 = instr[6] ? 5'd0 : rd;
      imm32 = instr[47:16];
      illegal_o = instr[15:12] != '0;
    end else if (CVA6Cfg.CustomInstrWidth >= 64 && size_bytes == 8 && instr[6:0] == 7'b0111111) begin
      valid_o = 1'b1;
      rs1 = instr[19:15];
      imm32 = instr[63:32];
      illegal_o = instr[14:12] != 3'b000 || instr[31:20] != '0;
    end

    // addi rd, rs1, 0
    instr_o = valid_o ? {12'b0, rs1, 3'b000, rd, riscv::OpcodeOpImm} : instr_i[31:0];
  end

  assign imm_o = {{(CVA6Cfg.XLEN - 32) {imm32[31]}}, imm32};

endmodule
