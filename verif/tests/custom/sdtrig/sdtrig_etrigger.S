# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   sdtrig_etrigger.S
#
#   etrigger: fires on the cause of an exception rather than on an address or a
#   value. tdata2 is a bitmask indexed by exception cause, so bit 2 selects an
#   illegal instruction.
#
#   An illegal instruction is used rather than an ecall: it raises its
#   exception without a privilege transition.
#
#   The trigger fires just before the first instruction of the trap handler: a
#   breakpoint exception, cause 3, is taken there. An action 0 trigger does not
#   fire in M-mode while MIE=0, which is the case in an M-mode handler. So the
#   test checks:
#     - an exception taken to M-mode keeps its own cause, 2;
#     - on a target with S-mode, an exception delegated to S-mode gives the
#       breakpoint, on the first instruction of the S-mode handler (mepc);
#     - with the cause mask emptied, the S-mode handler runs normally.
#
#   tdata1 layout for etrigger on RV32, as the module decodes it:
#     [31:28] type = 5   [27] dmode   [26] hit
#     [9] m   [7] s   [6] u   [5:0] action
#
#   Requires Sdtrig and SdtrigEtrigger.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

    .text
    .option norvc

    .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0
    csrsi mstatus, 8            # MIE: only the handler has MIE=0

    # --------------------------------------------------------------------
    # Arm on illegal instruction, cause 2, in M-mode and S-mode.
    # tdata1 = type 5, m, s, action 0; tdata2 = 1 << 2
    # --------------------------------------------------------------------
    csrw 0x7a0, zero            # tselect = 0
    li   t1, 0x4
    csrw 0x7a2, t1
    li   t1, TDATA1_VAL(5, 0, 0, 0x0000280)
    csrw 0x7a1, t1

    # --------------------------------------------------------------------
    # Taken to M-mode: the handler runs with MIE=0, the trigger stays out.
    # --------------------------------------------------------------------
    li   s8, 0                  # traps seen
    la   s9, m_done
    .word 0x00000000            # illegal
m_done:
    li   t2, 1
    bne  s8, t2, fail           # exactly one trap
    li   t2, 2
    bne  s10, t2, fail          # with its own cause

    csrr t0, misa
    li   t1, 1 << 18            # S
    and  t0, t0, t1
    beqz t0, pass

    # --------------------------------------------------------------------
    # Delegated to S-mode: the breakpoint is taken on s_handler.
    # --------------------------------------------------------------------
    la   t0, 1f
    csrw mtvec, t0              # skip the PMP setup on a target without PMP
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    .align 2
1:
    la   t0, trap_handler
    csrw mtvec, t0
    la   t0, s_handler
    csrw stvec, t0
    li   t0, 0x4
    csrw medeleg, t0

    li   s8, 0
    la   s9, break_done
    j    enter_s
break_done:
    li   t2, 1
    bne  s8, t2, fail
    li   t2, 3                  # breakpoint
    bne  s10, t2, fail
    la   t2, s_handler
    bne  s11, t2, fail          # before the first instruction of the handler

    # --------------------------------------------------------------------
    # Mask emptied: the S-mode handler runs, up to its ecall.
    # --------------------------------------------------------------------
    csrw 0x7a2, zero
    li   s8, 0
    la   s9, mask_done
    j    enter_s
mask_done:
    li   t2, 1
    bne  s8, t2, fail
    li   t2, 9                  # ecall from S-mode
    bne  s10, t2, fail

pass:
    csrw 0x7a1, zero
    li   a0, 0
    ret

fail:
    csrw 0x7a1, zero
    li   a0, 1
    ret

enter_s:
    la   t0, s_code
    csrw mepc, t0
    li   t0, 3 << 11            # MPP = S
    csrc mstatus, t0
    li   t0, 1 << 11
    csrs mstatus, t0
    mret
s_code:
    .word 0x00000000            # illegal, delegated to S-mode

    .align 6
s_handler:
    ecall

    # --------------------------------------------------------------------
    # Counts the trap in s8, records mcause in s10 and mepc in s11, and
    # returns to M-mode at s9.
    # --------------------------------------------------------------------
    .align 6
trap_handler:
    addi s8, s8, 1
    csrr s10, mcause
    csrr s11, mepc
    csrw mepc, s9
    li   t0, 3 << 11            # MPP = M
    csrs mstatus, t0
    mret
