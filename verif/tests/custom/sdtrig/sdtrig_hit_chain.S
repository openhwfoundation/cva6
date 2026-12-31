# ------------------------------------------------------------------------------
#   Copyright 2026 National University of Singapore
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
#
#   Contributors:
#     Flavien Solt, National University of Singapore - Original Author
# ------------------------------------------------------------------------------
#   sdtrig_hit_chain.S
#
#   hit1:hit0 of the links of a chain. A link is held back by the chain when
#   the links before it did not match: it does not fire and keeps hit 0. A
#   link that matches while the links before it matched may set hit, even if
#   the chain does not fire. The last link sets hit only when the chain fires.
#
#   Trigger 0 (chain=1) and trigger 1 (chain=0) watch loads, with the
#   breakpoint action. Three cases, each after writing both tdata1 (hit 0):
#     A. a load matches trigger 1 only: no breakpoint, hit 0 in both;
#     B. a load matches trigger 0 only: no breakpoint, hit0 in trigger 0,
#        hit 0 in trigger 1;
#     C. a load matches both: one breakpoint, hit0 in both.
#
#   Requires Sdtrig, SdtrigMcontrol6, SdtrigMcontrol6LoadAddr and
#   SdtrigTriggerChaining, with two triggers or more.
#   Exit code: 0 on success, else the number of the failing check.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

#define HIT_BITS ((1 << 25) | (1 << 22))
#define HIT_BEFORE (1 << 22)
#define LOAD_CHAIN TDATA1_VAL(6, 0, 0, 0x0000841)   // type 6, chain, m, load
#define LOAD_LAST  TDATA1_VAL(6, 0, 0, 0x0000041)   // type 6, m, load

    .text
    .option norvc

    .globl main
main:
    mv   s1, ra
    la   t0, trap_handler
    csrw mtvec, t0
    csrsi mstatus, 8            # MIE: triggers with action 0 may fire in M-mode
    li   s2, 0                  # breakpoints taken

    # A. trigger 0 on word_a, trigger 1 on word_b; load word_b
    la   a1, word_a
    la   a2, word_b
    call arm
    lw   a5, 0(a2)
    li   a3, 0                  # expected hit of trigger 0
    li   a4, 0                  # expected hit of trigger 1
    li   a6, 0                  # expected breakpoints
    li   a0, 1
    call check
    bnez a0, fail

    # B. same triggers; load word_a
    la   a1, word_a
    la   a2, word_b
    call arm
    lw   a5, 0(a1)
    li   a3, HIT_BEFORE
    li   a4, 0
    li   a6, 0
    li   a0, 4
    call check
    bnez a0, fail

    # C. both triggers on word_b; load word_b
    la   a1, word_b
    la   a2, word_b
    call arm
    lw   a5, 0(a2)
    li   a3, HIT_BEFORE
    li   a4, HIT_BEFORE
    li   a6, 1
    li   a0, 7
    call check
    bnez a0, fail
    li   a0, 0
fail:
    li   t0, 1
    csrw 0x7a0, t0
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000040)         # type 6, no operation
    csrw 0x7a1, t1
    csrw 0x7a0, zero
    csrw 0x7a1, t1
    mv   ra, s1
    ret

    # arm: trigger 0 on address a1 (chain set), trigger 1 on address a2;
    # both tdata1 written with hit 0. Clears the breakpoint count.
arm:
    csrw 0x7a0, zero
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000040)
    csrw 0x7a1, t1
    csrw 0x7a2, a1
    li   t1, LOAD_CHAIN
    csrw 0x7a1, t1
    li   t0, 1
    csrw 0x7a0, t0
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000040)
    csrw 0x7a1, t1
    csrw 0x7a2, a2
    li   t1, LOAD_LAST
    csrw 0x7a1, t1
    li   s2, 0
    ret

    # check: a0 = number of the first check of the case; returns 0 if the
    # breakpoint count is a6 and the hits of triggers 0 and 1 are a3 and a4,
    # otherwise the number of the failing check (a0, a0 + 1, a0 + 2).
check:
    bne  s2, a6, 1f
    addi a0, a0, 1
    li   t2, HIT_BITS
    csrw 0x7a0, zero
    csrr t1, 0x7a1
    and  t1, t1, t2
    bne  t1, a3, 1f
    addi a0, a0, 1
    li   t0, 1
    csrw 0x7a0, t0
    csrr t1, 0x7a1
    and  t1, t1, t2
    bne  t1, a4, 1f
    li   a0, 0
1:  ret

    # --------------------------------------------------------------------
    # Counts breakpoints and skips the instruction. t5 and t6 are scratch.
    # --------------------------------------------------------------------
    .align 6
trap_handler:
    csrr t5, mcause
    li   t6, 3                  # breakpoint
    bne  t5, t6, 1f
    addi s2, s2, 1
1:  csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret

    .data
    .align 3
word_a:
    .word 0
    .word 0
word_b:
    .word 0xCAFEBABE
    .word 0
