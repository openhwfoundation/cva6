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
#   sdtrig_chain_first_trigger.S
#
#   A chain starts on the first trigger with chain=1 after a trigger with
#   chain=0, or on the first trigger if that has chain=1: trigger 0 has no
#   previous trigger, so the chain bit of the last trigger does not reach it.
#
#   The last trigger has chain=1 and watches a store that never happens.
#   Trigger 0 has chain=0 and watches a load: the load must break, once, on
#   the load instruction.
#
#   Requires Sdtrig, SdtrigMcontrol6, SdtrigMcontrol6LoadAddr,
#   SdtrigMcontrol6Store and SdtrigTriggerChaining, with two triggers or more.
#   Exit code: 0 on success, else the number of the failing check.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

    .text
    .option norvc

    .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0
    csrsi mstatus, 8            # MIE: triggers with action 0 may fire in M-mode
    li   s2, 0                  # breakpoints taken
    li   s3, 0                  # mepc of the first one

    # last trigger: the highest tselect value that reads back
    li   s4, 0
1:  addi t0, s4, 1
    csrw 0x7a0, t0
    csrr t1, 0x7a0
    bne  t1, t0, 2f
    mv   s4, t0
    li   t2, 31
    bltu s4, t2, 1b
2:  li   a0, 1
    beqz s4, fail               # fewer than two triggers

    # last trigger: store to never_stored, chain set
    csrw 0x7a0, s4
    la   t1, never_stored
    csrw 0x7a2, t1
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000842)         # type 6, chain, m, store
    csrw 0x7a1, t1

    # trigger 0: load from watched_word, chain clear, action breakpoint
    csrw 0x7a0, zero
    la   t1, watched_word
    csrw 0x7a2, t1
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000041)         # type 6, m, load
    csrw 0x7a1, t1

    la   t0, watched_word
watched_load:
    lw   a5, 0(t0)

    li   a0, 2
    li   t1, 1
    bne  s2, t1, fail           # the load did not break exactly once
    li   a0, 3
    la   t1, watched_load
    bne  s3, t1, fail           # the break is not on the load
    li   a0, 0
    ret

fail:
    ret

    # --------------------------------------------------------------------
    # Counts breakpoints and keeps the first mepc, disarms trigger 0 and the
    # last trigger (type 6 kept, chain and operation bits cleared), then
    # skips the instruction. t5 and t6 are scratch.
    # --------------------------------------------------------------------
    .align 6
trap_handler:
    li   t5, TDATA1_VAL(6, 0, 0, 0x0000040)
    csrw 0x7a0, zero
    csrw 0x7a1, t5
    csrw 0x7a0, s4
    csrw 0x7a1, t5

    csrr t5, mcause
    li   t6, 3                  # breakpoint
    bne  t5, t6, 1f
    bnez s2, 2f
    csrr s3, mepc
2:  addi s2, s2, 1
1:  csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret

    .data
    .align 3
watched_word:
    .word 0xCAFEBABE
    .word 0
never_stored:
    .word 0
