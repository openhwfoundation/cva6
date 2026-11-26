# ------------------------------------------------------------------------------
#   Copyright 2026 Thales DIS France SAS
#   SPDX-License-Identifier: SHL-0.51
#
#   Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
#   (the "License"); you may not use this file except in compliance with the License.
#   You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
#   Unless required by applicable law or agreed to in writing, software, hardware and materials
#   distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
#   CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
#   governing permissions and limitations under the License.
#
#   Contributors:
#     Yannick Casamatta, Thales - Original Author
# ------------------------------------------------------------------------------
#   long_instr_alu.S
#
#   Results of the custom instructions longer than 32 bits (long_instr.h):
#   immediate shapes, rd = x0, rd = rs1, every 16-bit alignment in a fetch
#   block, a result read by the next instruction and by a branch.
#   LONG_INSTR_WIDTH (48 or 64) selects the formats; without C, only the
#   64-bit format runs. main returns 0, or the number of the failing check.
# ------------------------------------------------------------------------------

#include "long_instr.h"

#ifndef LONG_INSTR_WIDTH
#define LONG_INSTR_WIDTH 48
#endif

#if !defined(__riscv_compressed) && LONG_INSTR_WIDTH < 64
#error "without C, only the 64-bit format runs: LONG_INSTR_WIDTH must be 64"
#endif

// Fails with code n unless register r holds v. The immediates are sign
// extended to XLEN: v is written as the signed value.
#define CHECK(n, r, v) \
    li t6, v;          \
    li a0, n;          \
    bne r, t6, fail

    .text
#ifdef __riscv_compressed
    .option rvc
#endif
    .globl main
main:
#ifdef __riscv_compressed
    // li32: immediate shapes
    LI32_48(5, 0)
    CHECK(1, t0, 0)
    LI32_48(5, 0x12345678)
    CHECK(2, t0, 0x12345678)
    LI32_48(5, -2)
    CHECK(3, t0, -2)
    LI32_48(5, 0x80000000)
    CHECK(4, t0, -0x80000000)       // sign-extended on RV64
    LI32_48(5, 0x7fffffff)
    CHECK(5, t0, 0x7fffffff)

    // addi32 rd, rd, imm32
    li t0, 100
    ADDI32_48(5, 0x10000)
    CHECK(6, t0, 0x10064)
    ADDI32_48(5, -0x10064)
    CHECK(7, t0, 0)

    // rd = x0: no effect
    li t0, 7
    LI32_48(0, 0x55555555)
    li a0, 8
    bnez zero, fail
    CHECK(9, t0, 7)

    // read by the next instruction, then by a branch
    LI32_48(6, 41)
    addi t1, t1, 1
    CHECK(10, t1, 42)
    LI32_48(6, 3)
    li t2, 3
    li a0, 11
    bne t1, t2, fail

    // Every 16-bit alignment: a 2-byte nop shifts the next sequence by one
    // fragment. The sequence holds a 48-bit instruction surrounded by a
    // compressed and a 32-bit one, and is repeated over two blocks.
    .balign 8
    LI32_48(5, 0x1001)
    c.addi t0, 1
    ADDI32_48(5, 0x1000)
    addi t0, t0, 1
    CHECK(12, t0, 0x2003)

    .balign 8
    c.nop
    LI32_48(5, 0x2001)
    c.addi t0, 1
    ADDI32_48(5, 0x1000)
    addi t0, t0, 1
    CHECK(13, t0, 0x3003)

    .balign 8
    c.nop
    c.nop
    LI32_48(5, 0x3001)
    c.addi t0, 1
    ADDI32_48(5, 0x1000)
    addi t0, t0, 1
    CHECK(14, t0, 0x4003)

    .balign 8
    c.nop
    c.nop
    c.nop
    LI32_48(5, 0x4001)
    c.addi t0, 1
    ADDI32_48(5, 0x1000)
    addi t0, t0, 1
    CHECK(15, t0, 0x5003)

    // Back to back long instructions
    .balign 8
    LI32_48(5, 1)
    LI32_48(6, 2)
    LI32_48(7, 3)
    ADDI32_48(5, 10)
    ADDI32_48(6, 20)
    ADDI32_48(7, 30)
    add t0, t0, t1
    add t0, t0, t2
    CHECK(16, t0, 66)
#endif

#if LONG_INSTR_WIDTH >= 64
    // addi32 rd, rs1, imm32
    li t1, 5
    ADDI32_64(5, 6, 0x12340000)
    CHECK(20, t0, 0x12340005)
    CHECK(21, t1, 5)
    ADDI32_64(5, 5, -5)
    CHECK(22, t0, 0x12340000)
    ADDI32_64(5, 0, 0x80000000)
    CHECK(23, t0, -0x80000000)
    ADDI32_64(0, 6, 1)
    CHECK(24, t1, 5)

    // Every 16-bit alignment with C, the 64-bit instruction spanning two or
    // three 32-bit fetch blocks. nop and addi are 2 bytes with C, 4 without:
    // without C, the instruction starts at 0 and at 4 mod 8.
    .balign 8
    li t1, 1
    ADDI32_64(5, 6, 0x100)
    addi t0, t0, 1
    CHECK(25, t0, 0x102)

    .balign 8
    nop
    ADDI32_64(5, 6, 0x200)
    addi t0, t0, 1
    CHECK(26, t0, 0x202)

    .balign 8
    nop
    nop
    ADDI32_64(5, 6, 0x300)
    addi t0, t0, 1
    CHECK(27, t0, 0x302)

    .balign 8
    nop
    nop
    nop
    ADDI32_64(5, 6, 0x400)
    addi t0, t0, 1
    CHECK(28, t0, 0x402)

#ifdef __riscv_compressed
    // 48-bit and 64-bit mixed
    .balign 8
    LI32_48(5, 1)
    ADDI32_64(6, 5, 1)
    ADDI32_48(6, 1)
    ADDI32_64(7, 6, 1)
    CHECK(29, t2, 4)
#endif
#endif

    li a0, 0
    j exit

fail:
    j exit
