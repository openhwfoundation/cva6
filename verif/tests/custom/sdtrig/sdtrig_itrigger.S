# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   sdtrig_itrigger.S
#
#   itrigger: fires on the cause of an interrupt, the asynchronous counterpart of
#   etrigger. tdata2 is a bitmask indexed by the low bits of the cause, so bit 11
#   selects a machine external interrupt.
#
#   The trigger fires just before the first instruction of the trap handler. An
#   action 0 trigger does not fire in M-mode while MIE=0, which is the case in
#   an M-mode handler. So what is checked depends on the target:
#     - with S-mode, a supervisor software interrupt delegated to S-mode gives
#       a breakpoint, cause 3, on the first instruction of the S-mode handler;
#     - without S-mode, a machine external interrupt keeps its own cause, 11.
#       The interrupt agent of the UVM testbench raises it a fixed number of
#       cycles after irq_mei_hook retires.
#
#   tdata1 layout for itrigger on RV32, as the module decodes it:
#     [31:28] type = 4   [27] dmode   [26] hit
#     [9] m   [7] s   [6] u   [5:0] action
#
#   Requires Sdtrig and SdtrigItrigger.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

    .text
    .option norvc

    .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s8, 0                  # traps seen
    csrw 0x7a0, zero            # tselect = 0

    csrr t0, misa
    li   t1, 1 << 18            # S
    and  t0, t0, t1
    beqz t0, no_smode

    # --------------------------------------------------------------------
    # Supervisor software interrupt, cause 1, delegated to S-mode.
    # tdata1 = type 4, s, action 0; tdata2 = 1 << 1
    # --------------------------------------------------------------------
    li   t1, 0x2
    csrw 0x7a2, t1
    li   t1, TDATA1_VAL(4, 0, 0, 0x0000080)
    csrw 0x7a1, t1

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
    csrwi mideleg, 0x2          # SSIP
    csrwi mie, 0x2
    csrsi mip, 0x2
    la   s9, s_done
    la   t0, s_code
    csrw mepc, t0
    li   t0, 3 << 11            # MPP = S, SIE = 1
    csrc mstatus, t0
    li   t0, (1 << 11) | (1 << 1)
    csrs mstatus, t0
    mret
s_done:
    li   t2, 1
    bne  s8, t2, fail
    li   t2, 3                  # breakpoint
    bne  s10, t2, fail
    la   t2, s_handler
    bne  s11, t2, fail          # before the first instruction of the handler
    j    pass

s_code:
    j    s_code                 # the interrupt is taken here

    .align 6
s_handler:
    ecall                       # not reached: the breakpoint comes first

    # --------------------------------------------------------------------
    # Machine external interrupt, cause 11: the M-mode handler runs with
    # MIE=0, the trigger stays out.
    # tdata1 = type 4, m, action 0; tdata2 = 1 << 11
    # --------------------------------------------------------------------
no_smode:
    li   t1, 0x800
    csrw 0x7a2, t1
    li   t1, TDATA1_VAL(4, 0, 0, 0x0000200)
    csrw 0x7a1, t1
    la   s9, m_done
    li   t1, 0x800              # MEIE
    csrw mie, t1
    csrsi mstatus, 8            # MIE

    .globl irq_mei_hook
irq_mei_hook:
    nop

    #  Generous: the interrupt arrives a few tens of cycles in.
    li   t2, 4000
wait_loop:
    addi t2, t2, -1
    bnez t2, wait_loop
m_done:
    li   t2, 1
    bne  s8, t2, fail           # the interrupt was taken, once
    bgez s10, fail              # with its own cause: an interrupt
    andi t1, s10, 0x3f
    li   t2, 11
    bne  t1, t2, fail

pass:
    csrw 0x7a1, zero
    li   a0, 0
    ret

fail:
    csrw 0x7a1, zero
    li   a0, 1
    ret

    # --------------------------------------------------------------------
    # Counts the trap in s8, records mcause in s10 and mepc in s11, masks the
    # interrupts, and returns to M-mode at s9.
    # --------------------------------------------------------------------
    .align 6
trap_handler:
    addi s8, s8, 1
    csrr s10, mcause
    csrr s11, mepc
    csrw mie, zero
    csrw mepc, s9
    li   t0, 3 << 11            # MPP = M
    csrs mstatus, t0
    mret
