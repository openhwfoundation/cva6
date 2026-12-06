# ------------------------------------------------------------------------------
#   Copyright 2026 OpenHW Foundation
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   irq_hideleg_priority.S
#
#   Regression test for CVA6 issue #3687, RV64 with the H extension.
#
#   An interrupt delegated to VS-mode by hideleg must not hide a pending
#   interrupt that goes to HS-mode. VSSI and VSTI are both pending (hvip) and
#   enabled (hie). VSSI ranks above VSTI.
#     1. HS-mode, SIE=1, hideleg = VSSIP: VSSI cannot be taken in HS-mode,
#        VSTI must be taken to HS-mode (scause = interrupt | 6).
#     2. VS-mode, vsstatus.SIE=0, hideleg = VSSIP: VSSI is masked, VSTI goes
#        to HS-mode and must be taken (scause = interrupt | 6).
#     3. VS-mode, vsstatus.SIE=1, hideleg = VSSIP | VSTIP: both go to VS-mode,
#        VSSI must be taken to VS-mode (vscause = interrupt | 1).
#
#   Each case sets the CSRs from M-mode and enters the mode under test with
#   mret at target, where the interrupt must be taken. Each trap handler
#   records the first trap (mode, cause, epc) and goes back to M-mode with an
#   ecall. If no interrupt is taken, target runs the ecall.
# ------------------------------------------------------------------------------

#include "encoding.h"

#define CSR_HIDELEG   0x603
#define CSR_HIE       0x604
#define CSR_HVIP      0x645
#define CSR_HGATP     0x680
#define CSR_VSSTATUS  0x200
#define CSR_VSTVEC    0x205
#define CSR_VSATP     0x280

#define MSTATUS_MPV   (1 << 39)
#define IRQ_VS_TIMER  6
#define MPP_S         0x00000800
#define MIP_VSSIP     (1 << 2)
#define MIP_VSTIP     (1 << 6)
#define VS_IRQS       (MIP_VSSIP | MIP_VSTIP)

#define LVL_HS        2
#define LVL_VS        3

    .text
    .option norvc

    .globl main
main:
    la   t0, saved_ra
    sd   ra, 0(t0)

    la   t0, m_handler
    csrw mtvec, t0
    la   t0, hs_handler
    csrw stvec, t0
    la   t0, vs_handler
    csrw CSR_VSTVEC, t0
    csrw medeleg, zero

    # Bare mode in both stages, and a PMP entry giving access to everything.
    csrw satp, zero
    csrw CSR_VSATP, zero
    csrw CSR_HGATP, zero
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x0f
    csrw pmpcfg0, t0
    sfence.vma

    # a1: mstatus bits, a2: vsstatus bits, a4: hideleg, a6/a7: expected
    # level/cause, a3: case number
    li   a3, 1
    li   a1, MPP_S | MSTATUS_SIE
    li   a2, 0
    li   a4, MIP_VSSIP
    li   a6, LVL_HS
    li   a7, IRQ_VS_TIMER
    jal  a5, run_case

    li   a3, 2
    li   a1, MPP_S | MSTATUS_MPV
    li   a2, 0
    li   a4, MIP_VSSIP
    li   a6, LVL_HS
    li   a7, IRQ_VS_TIMER
    jal  a5, run_case

    li   a3, 3
    li   a1, MPP_S | MSTATUS_MPV
    li   a2, MSTATUS_SIE
    li   a4, VS_IRQS
    li   a6, LVL_VS
    li   a7, IRQ_S_SOFT             # VS-mode sees VSSI as SSI
    jal  a5, run_case

    li   a0, 0
    j    done

run_case:
    la   t0, trap_count
    sd   zero, 0(t0)
    li   t0, MSTATUS_MPV | MSTATUS_MPP | MSTATUS_MPIE | MSTATUS_MIE | MSTATUS_SIE | MSTATUS_SPIE
    csrc mstatus, t0
    csrs mstatus, a1
    li   t0, MSTATUS_SIE | MSTATUS_SPIE
    csrc CSR_VSSTATUS, t0
    csrs CSR_VSSTATUS, a2
    csrw CSR_HIDELEG, a4

    li   t0, VS_IRQS
    csrw CSR_HIE, t0
    csrw CSR_HVIP, t0
    la   t0, target
    csrw mepc, t0
    mret

target:
    ecall
    j    fail

# Called with j from m_handler, back in M-mode.
check_case:
    la   t0, trap_count
    ld   t1, 0(t0)
    li   t2, 1
    bne  t1, t2, fail

    la   t0, seen_level
    ld   t1, 0(t0)
    bne  t1, a6, fail

    la   t0, seen_cause
    ld   t1, 0(t0)
    li   t2, 1
    slli t2, t2, 63
    or   t2, t2, a7
    bne  t1, t2, fail

    la   t0, seen_epc
    ld   t1, 0(t0)
    la   t2, target
    bne  t1, t2, fail
    jr   a5

fail:
    mv   a0, a3
done:
    csrw CSR_HVIP, zero
    csrw CSR_HIE, zero
    la   t0, saved_ra
    ld   ra, 0(t0)
    ret

# ------------------------------------------------------------------------------
# t1: level, t2: cause, t3: epc. Records the first trap and counts them.
# ------------------------------------------------------------------------------
record:
    la   t0, trap_count
    ld   t4, 0(t0)
    bnez t4, 1f
    la   t0, seen_level
    sd   t1, 0(t0)
    la   t0, seen_cause
    sd   t2, 0(t0)
    la   t0, seen_epc
    sd   t3, 0(t0)
1:
    la   t0, trap_count
    addi t4, t4, 1
    sd   t4, 0(t0)
    ret

# ------------------------------------------------------------------------------
# M-mode handler: ecalls end the case, any interrupt is unexpected.
# ------------------------------------------------------------------------------
    .align 6
m_handler:
    csrr t2, mcause
    bgez t2, 1f
    li   t1, 1
    csrr t3, mepc
    jal  record
    csrw mie, zero
1:
    csrw CSR_HVIP, zero
    j    check_case

    .align 6
hs_handler:
    li   t1, LVL_HS
    csrr t2, scause
    csrr t3, sepc
    jal  record
    ecall

    .align 6
vs_handler:
    li   t1, LVL_VS
    csrr t2, scause
    csrr t3, sepc
    jal  record
    ecall

    .data
    .align 3
saved_ra:
    .dword 0
trap_count:
    .dword 0
seen_level:
    .dword 0
seen_cause:
    .dword 0
seen_epc:
    .dword 0
