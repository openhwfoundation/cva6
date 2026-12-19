# ------------------------------------------------------------------------------
#   Copyright 2026 Flavien Solt
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# ------------------------------------------------------------------------------
#   long_instr_48_no_c.S
#
#   The 48-bit custom format exists only with C. The test runs a 48-bit
#   li32 t0 whose imm32 has a nonzero upper half, followed by c.addi a1, 1.
#   With C, li32 sets t0 = sext(imm32) and c.addi runs at +6. Without C,
#   the first 4 bytes raise an illegal instruction exception with mepc on
#   them and t0 unchanged; the handler resumes at mepc + 4, where the upper
#   half of imm32 and c.addi read as addi x0, a1, 88. Any other outcome,
#   such as t0 = lower half of imm32 without a trap, fails.
#   main returns 0, or the number of the failing check.
# ------------------------------------------------------------------------------

#include "encoding.h"

#define CHECK(n, r, v) \
    li t6, v;          \
    li a0, n;          \
    bne r, t6, fail

    .text
    .globl main
main:
    la t0, trap
    csrw mtvec, t0
    li s1, 0
    li s2, 0
    li s3, 0
    li a1, 0
    li t0, 0x1234

    // li32 t0, 0x80130011, then c.addi a1, 1. Without C, the bytes at +4
    // are addi x0, a1, 88 (0x05858013).
    .balign 4
1:  .2byte 0x02df, 0x0011, 0x8013
    .2byte 0x0585

    la t1, 1b
    bnez s1, 2f

    // Executed: only with C
#ifndef __riscv_compressed
    li a0, 1
    j fail
#endif
    CHECK(2, t0, 0x80130011 - 0x100000000)
    CHECK(3, a1, 1)
    j 3f

    // Trapped: only without C
2:
#ifdef __riscv_compressed
    li a0, 4
    j fail
#endif
    CHECK(5, s1, 1)
    CHECK(6, s2, CAUSE_ILLEGAL_INSTRUCTION)
    li a0, 7
    bne s3, t1, fail
    CHECK(8, t0, 0x1234)
    CHECK(9, a1, 0)

3:  li a0, 0
    j exit

fail:
    j exit

    // Count the exception, record mcause and mepc, resume at mepc + 4
    .balign 4
trap:
    csrr s2, mcause
    csrr s3, mepc
    addi s1, s1, 1
    addi t5, s3, 4
    csrw mepc, t5
    li t5, MSTATUS_MPP
    csrs mstatus, t5
    mret
