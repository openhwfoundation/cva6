# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   lr_guest_page_fault_rv64.S
#
#   LR raises the exceptions of a load ("load and load-reserved instructions
#   generate load exceptions", privileged specification, mcause), also for a
#   guest page fault. With MPRV=1, MPV=1, MPP=S, vsatp Bare and hgatp Sv39x4,
#   an address with bits 63:41 not all zero is an invalid guest physical
#   address: a guest page fault (hypervisor specification, Sv39x4).
#     1. lr.d: load guest page fault (21).
#     2. lr.w: load guest page fault (21).
#     3. sc.d: store/AMO guest page fault (23).
#     4. ld:   load guest page fault (21), the reference.
#   mstatus.GVA is set. mtval is not checked: base_rv64_h also runs on
#   targets without TvalEn.
#   The exit code is the number of the failing check (100 + check when the
#   trap is wrong, 200 + check when no trap was taken).
# ------------------------------------------------------------------------------

    .equ LD_GUEST_PAGE_FAULT, 21
    .equ ST_GUEST_PAGE_FAULT, 23
    .equ MSTATUS_MPP,       0x0000000000001800
    .equ MSTATUS_MPP_S,     0x0000000000000800
    .equ MSTATUS_MPRV,      0x0000000000020000
    .equ MSTATUS_MPV,       0x0000008000000000
    .equ MSTATUS_GVA,       0x0000004000000000
    .equ HGATP_SV39X4,      0x8000000000000000
    # Bit 41 set: not a valid Sv39x4 guest physical address.
    .equ BAD_GPA,           0x0000020080000000

# One access with MPRV=1, MPV=1, MPP=S that must trap with the given cause.
    .macro FAULT num, insn, cause
    li t0, \cause
    li t2, \num
    call set_expected
    li t4, MSTATUS_MPP | MSTATUS_MPV
    csrc mstatus, t4
    li t4, MSTATUS_MPP_S | MSTATUS_MPV | MSTATUS_MPRV
    csrs mstatus, t4
    .option push
    .option norvc
    \insn
    .option pop
    call check_trapped
    .endm

    .section .text
    .globl main
main:
    # All memory accessible below M-mode.
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    csrw satp, zero
    csrw vsatp, zero

    # hgatp Sv39x4 with an empty root: the canonical check faults first.
    la t0, gstage_root
    srli t0, t0, 12
    li t1, HGATP_SV39X4
    or t0, t0, t1
    csrw hgatp, t0
    hfence.vvma
    hfence.gvma

    li s1, BAD_GPA
    FAULT 1, "lr.d t3, (s1)", LD_GUEST_PAGE_FAULT
    FAULT 2, "lr.w t3, (s1)", LD_GUEST_PAGE_FAULT
    FAULT 3, "sc.d t3, zero, (s1)", ST_GUEST_PAGE_FAULT
    FAULT 4, "ld t3, 0(s1)", LD_GUEST_PAGE_FAULT

    csrw hgatp, zero
    hfence.gvma
    li a0, 0
fail:
    tail exit

# t0: expected mcause, t2: check number
set_expected:
    la t4, expected
    sd t0, 0(t4)
    sd t2, 8(t4)
    la t4, trap_seen
    sd zero, 0(t4)
    ret

# Fails with 200 + check when the expected trap was not taken.
check_trapped:
    li t4, MSTATUS_MPRV | MSTATUS_MPV
    csrc mstatus, t4
    la t4, trap_seen
    ld t4, 0(t4)
    bnez t4, 1f
    la t4, expected
    ld a0, 8(t4)
    addi a0, a0, 200
    j fail
1:  ret

# a0 = mcause, a1 = mepc (crt.S). Returns the resume address in a0.
    .globl handle_trap
handle_trap:
    # Read GVA before anything else can change mstatus.
    csrr t3, mstatus
    li t4, MSTATUS_MPRV | MSTATUS_MPV
    csrc mstatus, t4
    la t5, expected
    ld t6, 0(t5)
    bne a0, t6, trap_fail
    li t4, MSTATUS_GVA
    and t4, t3, t4
    beqz t4, trap_fail
    la t4, trap_seen
    li t6, 1
    sd t6, 0(t4)
    # Skip the faulting access (no compressed instruction in this test).
    addi a0, a1, 4
    ret

trap_fail:
    ld a0, 8(t5)
    addi a0, a0, 100
    tail exit

    .section .data
    .align 3
expected:
    .dword 0                    # mcause
    .dword 0                    # check number
trap_seen:
    .dword 0

    .section .page_table, "aw", @progbits
    # The Sv39x4 root is 16 KiB and 16 KiB aligned.
    .balign 16384
gstage_root:
    .zero 16384
