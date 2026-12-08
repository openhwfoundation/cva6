# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   pmp_write_then_access_test.S
#
#   A write to pmpcfg applies to the load or store right behind it (#3653).
#   In M-mode, with locked TOR entries:
#     1. entries unlocked: stores to both regions succeed.
#     2. csrw locks entry 1 (no permission), then lw from it.
#     3. csrw locks entry 2 (R only), then sw to it.
#     4. lw from entry 2 returns the value stored in 1.
#   In 2 and 3, a DIVU then four independent loads on cache lines not read
#   before precede the csrw: its commit waits for their data while the access
#   behind it reaches the PMP check.
#
#   Pass (exit 0): 2 raises a load access fault (5) and leaves the destination
#   register unchanged, 3 a store access fault (7) and leaves memory unchanged.
#   Exit code: number of the failing check, 10 for an unexpected trap, 20 when
#   the guard (mcycle read in place of the csrw, other fresh lines) sees the
#   loads hold the commit less than WINDOW_MIN cycles: the access would not be
#   checked while the csrw waits.
#
#   Limits: with S-mode, an SFENCE.VMA follows the csrw (required by the
#   specification) and the guard does not run: there, the test does not check
#   the flush of the pipeline. WINDOW_MIN is tuned on the current targets.
# ------------------------------------------------------------------------------

    .equ CAUSE_LOAD_ACCESS,  5
    .equ CAUSE_STORE_ACCESS, 7
    .equ CFG_TOR,            0x08
    .equ CFG_L,              0x80
    .equ CFG_R,              0x01
    .equ CFG_RWX,            0x07
    .equ CFG_E0,             (CFG_TOR | CFG_RWX)
    .equ CFG_E3,             ((CFG_TOR | CFG_RWX) << 24)
    .equ CFG_UNLOCKED,       CFG_E3 | ((CFG_TOR | CFG_R) << 16) | ((CFG_TOR | CFG_R) << 8) | CFG_E0
    .equ CFG_LOCK_1,         CFG_E3 | ((CFG_TOR | CFG_R) << 16) | ((CFG_L | CFG_TOR) << 8) | CFG_E0
    .equ CFG_LOCK_2,         CFG_E3 | ((CFG_L | CFG_TOR | CFG_R) << 16) | ((CFG_L | CFG_TOR) << 8) | CFG_E0
    .equ VALUE,              0x11111111
    .equ SENTINEL,           0x5a5a5a5a
    .equ BLIND,              20
    .equ LINE,               64
    .equ WINDOW_MIN,         4

# t3 = \base after a long division (t3 depends on it, the value is \base).
    .macro SLOW_ADDR base
    li t3, -1
    li t4, 1
    divu t3, t3, t4
    andi t3, t3, 0
    add t3, t3, \base
    .endm

# Four independent loads on the fresh lines \first to \first+3 at t3.
    .macro SLOW_LOADS first
    lw a2, (\first)*LINE(t3)
    lw a3, (\first+1)*LINE(t3)
    lw a4, (\first+2)*LINE(t3)
    lw a5, (\first+3)*LINE(t3)
    .endm

    .text
    .globl main
main:
    la s0, region_a
    la s1, region_b
    la t0, trap_count
    sw zero, 0(t0)
    la t0, expect_cause
    sw zero, 0(t0)

    # Entry 0: TOR [0, region_a): RWX.
    # Entry 1: TOR [region_a, region_b): R only.
    # Entry 2: TOR [region_b, region_end): R only.
    # Entry 3: TOR [region_end, max): RWX.
    la t0, region_a
    srli t0, t0, 2
    csrw pmpaddr0, t0
    la t0, region_b
    srli t0, t0, 2
    csrw pmpaddr1, t0
    la t0, region_end
    srli t0, t0, 2
    csrw pmpaddr2, t0
    li t0, -1
    csrw pmpaddr3, t0

    # S-mode targets need an SFENCE.VMA after the PMP write (s3 = misa.S).
    csrr s3, misa
    srli s3, s3, 18
    andi s3, s3, 1

    # 1. Entries 1 and 2 unlocked: M-mode is not restricted.
    li a0, 1
    li t0, CFG_UNLOCKED
    csrw pmpcfg0, t0
    li t1, VALUE
    sw t1, 0(s0)
    sw t1, 0(s1)
    call no_trap

    # 2. Lock entry 1 with no permission; the load right behind the csrw must
    #    fault and leave t1 unchanged.
    li a0, 2
    li t2, CAUSE_LOAD_ACCESS
    call set_expect
    li t0, CFG_LOCK_1
    li t1, SENTINEL
    .option push
    .option norvc
    bnez s3, 4f
    la s2, slow_2
    call window_guard
    # The csrw is issued behind the loads, its commit waits for their data.
    SLOW_ADDR s2
    SLOW_LOADS 4
    csrw pmpcfg0, t0
    lw t1, 0(s0)
    j 5f
4:  csrw pmpcfg0, t0
    sfence.vma
    lw t1, 0(s0)
5:
    .option pop
    call one_trap
    li t2, SENTINEL
    bne t1, t2, fail

    # 3. Lock entry 2 with R only; the store right behind the csrw must fault.
    li a0, 3
    li t2, CAUSE_STORE_ACCESS
    call set_expect
    li t0, CFG_LOCK_2
    .option push
    .option norvc
    bnez s3, 4f
    la s2, slow_3
    call window_guard
    SLOW_ADDR s2
    SLOW_LOADS 4
    csrw pmpcfg0, t0
    sw zero, 0(s1)
    j 5f
4:  csrw pmpcfg0, t0
    sfence.vma
    sw zero, 0(s1)
5:
    .option pop
    call one_trap

    # 4. Reading region_b is still allowed, and the faulting store did not
    #    write it.
    li a0, 4
    li t2, 0
    call set_expect
    lw t1, 0(s1)
    call no_trap
    li t2, VALUE
    bne t1, t2, fail

    li a0, 0
fail:
    tail exit

# The block of a check on the lines 0-3 of s2, with mcycle reads around the
# loads: t5 is read just before them, t6 commits after their data. Fails with
# 20 when t6 - t5 < WINDOW_MIN. a6 = measured cycles.
window_guard:
    SLOW_ADDR s2
    csrr t5, mcycle
    SLOW_LOADS 0
    csrr t6, mcycle
    sub a6, t6, t5
    li t4, WINDOW_MIN
    bltu a6, t4, blind
    ret

blind:
    li a0, BLIND
    tail exit

# Expect a trap of cause t2 (0: none) and clear the trap count.
set_expect:
    la t3, expect_cause
    sw t2, 0(t3)
    la t3, trap_count
    sw zero, 0(t3)
    ret

# Fail with the current check number unless exactly 0 / 1 trap was taken.
no_trap:
    la t3, trap_count
    lw t3, 0(t3)
    bnez t3, fail
    ret

one_trap:
    la t3, trap_count
    lw t3, 0(t3)
    li t4, 1
    bne t3, t4, fail
    ret

# a0 = mcause, a1 = mepc (crt.S). Only the cause in expect_cause is expected.
    .globl handle_trap
handle_trap:
    la t3, expect_cause
    lw t3, 0(t3)
    beqz t3, unexpected
    bne a0, t3, unexpected
    la t3, trap_count
    lw t4, 0(t3)
    addi t4, t4, 1
    sw t4, 0(t3)
    # Skip the 4-byte load or store.
    addi a0, a1, 4
    ret

unexpected:
    li a0, 10
    tail exit

    .section .data
    .align 2
trap_count:
    .word 0
expect_cause:
    .word 0
    .balign 4096
region_a:
    .zero 4096
region_b:
    .zero 4096
region_end:
# One line per load, read once: guard lines 0-3, check lines 4-7.
    .balign LINE
slow_2:
    .fill 8*LINE/4, 4, 2
slow_3:
    .fill 8*LINE/4, 4, 3
