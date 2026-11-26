// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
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
