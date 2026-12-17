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

// Encoding of the custom instructions longer than 32 bits that CVA6 runs
// with CustomInstrWidth (core/custom_long_decoder.sv)
//
//   48-bit, bits [5:0] = 011111, [6] op, [11:7] rd, [47:16] imm32
//     ADDI32_48 rd, imm32   rd = rd + sext(imm32)
//     LI32_48   rd, imm32   rd = sext(imm32)
//   64-bit, bits [6:0] = 0111111, [11:7] rd, [14:12] 000, [19:15] rs1,
//   [63:32] imm32
//     ADDI32_64 rd, rs1, imm32   rd = rs1 + sext(imm32)
//
// The register operands are numbers (x5 is 5): .insn takes a constant.

#ifndef LONG_INSTR_H
#define LONG_INSTR_H

#define LONG48(op, rd, imm) \
  .insn 6, (((imm) & 0xffffffff) << 16) | ((rd) << 7) | ((op) << 6) | 0x1f

#define ADDI32_48(rd, imm) LONG48(0, rd, imm)
#define LI32_48(rd, imm)   LONG48(1, rd, imm)

#define ADDI32_64(rd, rs1, imm) \
  .insn 8, (((imm) & 0xffffffff) << 32) | ((rs1) << 15) | ((rd) << 7) | 0x3f

// Reserved encodings, illegal
#define LONG48_RESERVED(rd) .insn 6, (1 << 12) | ((rd) << 7) | 0x1f
#define LONG64_RESERVED(rd) .insn 8, (1 << 12) | ((rd) << 7) | 0x3f

#endif
