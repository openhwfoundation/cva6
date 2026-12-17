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
#   long_instr_flow.S
#
#   Control flow around the custom instructions longer than 32 bits: a long
#   instruction as a branch, jal or jalr target, followed by a branch, a call
#   or a return, at the end of a loop body; a reserved encoding of each length
#   raises an illegal instruction exception with mepc on it.
#   LONG_INSTR_WIDTH (48 or 64) selects the formats; without C, only the
#   64-bit format runs. main returns 0, or the number of the failing check.
# ------------------------------------------------------------------------------

#include "long_instr.h"
#include "encoding.h"

#ifndef LONG_INSTR_WIDTH
#define LONG_INSTR_WIDTH 48
#endif

#if !defined(__riscv_compressed) && LONG_INSTR_WIDTH < 64
#error "without C, only the 64-bit format runs: LONG_INSTR_WIDTH must be 64"
#endif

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
    la t0, trap
    csrw mtvec, t0

#ifdef __riscv_compressed

    // Taken branch to a long instruction
    li t0, 0
    beqz t0, 1f
    li a0, 1
    j fail
    .balign 4
    c.nop
1:  LI32_48(5, 0x11)
    CHECK(2, t0, 0x11)

    // Not-taken branch followed by a long instruction
    li t1, 1
    beqz t1, fail
    LI32_48(5, 0x22)
    CHECK(3, t0, 0x22)

    // jal and jalr to a long instruction
    jal ra, 2f
    CHECK(4, t0, 0x33)
    la t1, 3f
    jalr ra, t1
    CHECK(5, t0, 0x44)

    // Call right after a long instruction: the return address is past it
    LI32_48(5, 0x55)
    call func_ret_long
    CHECK(6, t0, 0x56)
    CHECK(7, a1, 0x66)

    // Branch right after a long instruction, taken
    LI32_48(5, 0)
    beqz t0, 4f
    li a0, 8
    j fail
4:
    // Loop whose body ends with a long instruction: the backward branch
    // after it is predicted from its own address
    li t1, 0
    li t2, 20
5:  addi t2, t2, -1
    ADDI32_48(6, 3)
    bnez t2, 5b
    CHECK(9, t1, 60)

    // Loop over a call to a function returning to a long instruction
    li t2, 8
    li t1, 0
6:  call func_ret_long
    ADDI32_48(6, 1)
    addi t2, t2, -1
    bnez t2, 6b
    CHECK(10, t1, 8)
#endif

#if LONG_INSTR_WIDTH >= 64
    // The same with the 64-bit format
    jal ra, 7f
    CHECK(11, t0, 0x77)
    li t1, 0
    li t2, 10
8:  addi t2, t2, -1
    ADDI32_64(6, 6, 5)
    bnez t2, 8b
    CHECK(12, t1, 50)
#endif

    // Reserved encodings: illegal instruction, skipped by the handler
    li s1, 0
#ifdef __riscv_compressed
    .balign 4
    c.nop
9:  LONG48_RESERVED(5)
    CHECK(13, s1, 1)
    la t1, 9b
    CHECK(14, s2, CAUSE_ILLEGAL_INSTRUCTION)
    li a0, 15
    bne s3, t1, fail
#endif
#if LONG_INSTR_WIDTH >= 64
10: LONG64_RESERVED(5)
#ifdef __riscv_compressed
    CHECK(16, s1, 2)
#else
    CHECK(16, s1, 1)
    CHECK(18, s2, CAUSE_ILLEGAL_INSTRUCTION)
#endif
    la t1, 10b
    li a0, 17
    bne s3, t1, fail
#endif

    li a0, 0
    j exit

fail:
    j exit

#ifdef __riscv_compressed
    .balign 4
    c.nop
2:  LI32_48(5, 0x33)
    ret

    .balign 4
3:  LI32_48(5, 0x44)
    ret

    // Returns with a long instruction as its last one before the ret.
    // Writes t0 and a1 only.
func_ret_long:
    addi t0, t0, 1
    LI32_48(11, 0x66)
    ret
#endif

#if LONG_INSTR_WIDTH >= 64
    // 2 bytes with C, 4 without
    .balign 4
    nop
7:  ADDI32_64(5, 0, 0x77)
    ret
#endif

    // Illegal instruction: count it, record the cause and mepc, and resume
    // after the instruction. Its length comes from its first bits, as for
    // the decoder: 48 bits if [5:0] = 011111, 64 bits otherwise.
    .balign 4
trap:
    csrr s2, mcause
    csrr s3, mepc
    addi s1, s1, 1
    lhu t5, 0(s3)
    andi t5, t5, 0x3f
    li t4, 0x1f
    addi s3, s3, 6
    beq t5, t4, 1f
    addi s3, s3, 2
1:  csrw mepc, s3
    addi s3, s3, -6
    beq t5, t4, 2f
    addi s3, s3, -2
2:  li t5, MSTATUS_MPP
    csrs mstatus, t5
    mret
