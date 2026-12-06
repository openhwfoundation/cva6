# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   lr_exception_cause_rv64.S
#
#   LR goes through the store unit of CVA6, but "load and load-reserved
#   instructions generate load exceptions, whereas store, store-conditional,
#   and AMO instructions generate store/AMO exceptions" (privileged
#   specification, mcause). Each check traps and compares mcause and mtval:
#     1-2. lr.w and lr.d at a misaligned address: load address misaligned (4).
#     3.   sc.d at the same address: store/AMO address misaligned (6).
#     4-5. lr.w and lr.d at a non-canonical address with Sv39 translation
#          (MPRV, MPP=S): load page fault (13).
#     6.   sc.d at the same address: store/AMO page fault (15).
#   It also checks that a non-trapping LR/SC pair still works: the LR reads
#   the memory value and the SC that follows it succeeds.
#   The exit code is the number of the failing check (100 + check when the
#   trap is wrong, 200 + check when no trap was taken).
# ------------------------------------------------------------------------------

    .equ LD_MISALIGNED,   4
    .equ ST_MISALIGNED,   6
    .equ LD_PAGE_FAULT,   13
    .equ ST_PAGE_FAULT,   15
    .equ MSTATUS_MPP,     0x00001800
    .equ MSTATUS_MPP_S,   0x00000800
    .equ MSTATUS_MPRV,    0x00020000
    .equ SATP_MODE_SV39,  0x8000000000000000
    # bit 39 set, bit 38 clear: not canonical for Sv39. Bits 38:0 fall in the
    # identity gigapage, so only the canonical check faults.
    .equ NONCANON_VA,     0x0000008080000000
    .equ PATTERN,         0x0123456789abcdef

# One access that must trap with the given cause and mtval = its address.
# With \sdata = 1 the access is translated: MPRV = 1, MPP = S, set only after
# set_expected so that the test bookkeeping itself is not translated.
    .macro FAULT num, insn, addr_reg, cause, sdata=0
    li t0, \cause
    mv t1, \addr_reg
    li t2, \num
    call set_expected
    .if \sdata
    call enable_s_data
    .endif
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

    la t0, trap_seen
    sd zero, 0(t0)

    # A non-trapping LR/SC pair: LR reads the value, SC writes and succeeds.
    li t0, PATTERN
    la s0, lr_data
    sd t0, 0(s0)
    li a0, 10
    .option push
    .option norvc
    lr.d t1, (s0)
    sc.d t2, zero, (s0)
    .option pop
    bne t1, t0, fail
    li a0, 11
    bnez t2, fail
    li a0, 12
    ld t1, 0(s0)
    bnez t1, fail

    # 1-3. Misaligned LR and SC, no translation.
    addi s1, s0, 2
    FAULT 1, "lr.w t3, (s1)", s1, LD_MISALIGNED
    addi s1, s0, 4
    FAULT 2, "lr.d t3, (s1)", s1, LD_MISALIGNED
    FAULT 3, "sc.d t3, zero, (s1)", s1, ST_MISALIGNED

    # Sv39: l2[2] is an identity gigapage for 0x8000_0000 .. 0xBFFF_FFFF.
    la t1, root_pt
    li t0, 0x80000000
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, 0xcf            # D A X W R V
    sd t0, 16(t1)
    la t0, root_pt
    srli t0, t0, 12
    li t1, SATP_MODE_SV39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma

    # 4-6. Non-canonical LR and SC: data accesses translated with MPRV, MPP=S.
    li s1, NONCANON_VA
    FAULT 4, "lr.w t3, (s1)", s1, LD_PAGE_FAULT, 1
    FAULT 5, "lr.d t3, (s1)", s1, LD_PAGE_FAULT, 1
    FAULT 6, "sc.d t3, zero, (s1)", s1, ST_PAGE_FAULT, 1

    csrw satp, zero
    sfence.vma
    li a0, 0
fail:
    tail exit

# t0: expected mcause, t1: expected mtval, t2: check number
set_expected:
    la t4, expected
    sd t0, 0(t4)
    sd t1, 8(t4)
    sd t2, 16(t4)
    la t4, trap_seen
    sd zero, 0(t4)
    ret

# Fails with 200 + check when the expected trap was not taken.
check_trapped:
    li t4, MSTATUS_MPRV
    csrc mstatus, t4
    la t4, trap_seen
    ld t4, 0(t4)
    bnez t4, 1f
    la t4, expected
    ld a0, 16(t4)
    addi a0, a0, 200
    j fail
1:  ret

# Data accesses below M-mode, with the translation of S-mode.
enable_s_data:
    li t4, MSTATUS_MPP
    csrc mstatus, t4
    li t4, MSTATUS_MPP_S
    csrs mstatus, t4
    li t4, MSTATUS_MPRV
    csrs mstatus, t4
    ret

# a0 = mcause, a1 = mepc (crt.S). Returns the resume address in a0.
    .globl handle_trap
handle_trap:
    li t4, MSTATUS_MPRV
    csrc mstatus, t4
    la t5, expected
    ld t6, 0(t5)
    bne a0, t6, trap_fail
    csrr t4, mtval
    ld t6, 8(t5)
    bne t4, t6, trap_fail
    la t4, trap_seen
    li t6, 1
    sd t6, 0(t4)
    # Skip the faulting access (no compressed instruction in this test).
    addi a0, a1, 4
    ret

trap_fail:
    ld a0, 16(t5)
    addi a0, a0, 100
    tail exit

    .section .data
    .align 3
expected:
    .dword 0                    # mcause
    .dword 0                    # mtval
    .dword 0                    # check number
trap_seen:
    .dword 0
lr_data:
    .dword 0
    .dword 0

    .section .page_table, "aw", @progbits
    .balign 4096
root_pt:
    .zero 4096
