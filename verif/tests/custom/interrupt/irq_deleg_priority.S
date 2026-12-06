# ------------------------------------------------------------------------------
#   Copyright 2026 OpenHW Foundation
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   irq_deleg_priority.S
#
#   Regression test for CVA6 issues #3199 and #3706.
#
#   Interrupts to M-mode take priority over any interrupts to lower privilege
#   modes. With mideleg delegating SEI only, a pending and enabled SEI and STI
#   must give an M-mode trap with STI (mcause = interrupt | 5), whatever the
#   current privilege mode:
#     - M-mode with MIE=1: SEI is delegated and cannot be taken, STI must be.
#     - S-mode with SIE=1: STI must be taken before the delegated SEI.
#     - S-mode with SIE=0: SEI cannot be taken, STI must be.
#     - U-mode: STI must be taken before the delegated SEI.
#
#   Each case sets mie and mip from M-mode, then enters the mode under test
#   with mret at target, where the interrupt must be taken. If no interrupt
#   is taken, target runs an ecall. If SEI is taken to S-mode, the S-mode
#   handler counts it and runs an ecall.
# ------------------------------------------------------------------------------

#include "encoding.h"

#if __riscv_xlen == 64
# define LREG ld
# define SREG sd
#else
# define LREG lw
# define SREG sw
#endif

#define IRQ_ENABLES (MIP_STIP | MIP_SEIP)
#define MPP_S       0x00000800

    .text
    .option norvc

    .globl main
main:
    la   t0, saved_ra
    SREG ra, 0(t0)

    la   t0, m_handler
    csrw mtvec, t0
    la   t0, s_handler
    csrw stvec, t0
    csrw medeleg, zero
    li   t0, MIP_SEIP
    csrw mideleg, t0

    # Bare mode, and a PMP entry giving S/U-mode access to everything.
    csrw satp, zero
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x0f
    csrw pmpcfg0, t0
    sfence.vma

    li   a3, 1
    li   a1, MSTATUS_MPP            # M-mode, MIE=1 after mret
    li   a2, MSTATUS_MPIE
    jal  a5, run_case
    li   a3, 2
    li   a1, MPP_S                  # S-mode, SIE=1
    li   a2, MSTATUS_SIE
    jal  a5, run_case
    li   a3, 3
    li   a1, MPP_S                  # S-mode, SIE=0
    li   a2, 0
    jal  a5, run_case
    li   a3, 4
    li   a1, 0                      # U-mode
    li   a2, 0
    jal  a5, run_case

    li   a0, 0
    j    done

# ------------------------------------------------------------------------------
# a1: mstatus.MPP, a2: mstatus.MPIE/SIE to set, a3: case number.
# Comes back to a5 through m_handler, then checks what it recorded.
# ------------------------------------------------------------------------------
run_case:
    la   t0, s_trap_count
    SREG zero, 0(t0)
    li   t0, MSTATUS_MPP | MSTATUS_MPIE | MSTATUS_MIE | MSTATUS_SIE | MSTATUS_SPIE
    csrc mstatus, t0
    csrs mstatus, a1
    csrs mstatus, a2

    # mstatus.MIE is 0: nothing is taken in M-mode before the mret.
    li   t0, IRQ_ENABLES
    csrw mie, t0
    csrs mip, t0
    la   t0, target
    csrw mepc, t0
    mret

target:
    ecall
    j    fail

# Called with jr from m_handler, back in M-mode.
check_case:
    la   t0, seen_mcause
    LREG t1, 0(t0)
    li   t2, 1
    slli t2, t2, __riscv_xlen - 1
    ori  t2, t2, IRQ_S_TIMER
    bne  t1, t2, fail

    la   t0, seen_mepc
    LREG t1, 0(t0)
    la   t2, target
    bne  t1, t2, fail

    la   t0, s_trap_count
    LREG t1, 0(t0)
    bnez t1, fail
    jr   a5

fail:
    csrw mie, zero
    mv   a0, a3
done:
    la   t0, saved_ra
    LREG ra, 0(t0)
    ret

# ------------------------------------------------------------------------------
# M-mode handler: records mcause and mepc, clears the interrupts, and goes
# to check_case in M-mode.
# ------------------------------------------------------------------------------
    .align 6
m_handler:
    csrr t1, mcause
    la   t0, seen_mcause
    SREG t1, 0(t0)
    csrr t1, mepc
    la   t0, seen_mepc
    SREG t1, 0(t0)

    csrw mie, zero
    li   t0, IRQ_ENABLES
    csrc mip, t0
    j    check_case

# ------------------------------------------------------------------------------
# S-mode handler: only reached if SEI is taken to S-mode.
# ------------------------------------------------------------------------------
    .align 6
s_handler:
    la   t0, s_trap_count
    LREG t1, 0(t0)
    addi t1, t1, 1
    SREG t1, 0(t0)
    ecall
    j    s_handler

    .data
    .align 3
saved_ra:
    .dword 0
seen_mcause:
    .dword 0
seen_mepc:
    .dword 0
s_trap_count:
    .dword 0
