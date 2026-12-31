# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test for CVA6 issue #3856.
#
# Under two-stage translation, a PTE with a reserved Svnapot encoding
# (N = 1 on a superpage, or on a 4 KiB page with PPN[3:0] other than
# 1000) must stop the walk. At the VS stage it raises a page fault; at
# the G stage, for the implicit read of a VS-stage PTE, it raises a
# guest-page fault. A valid 64 KiB page still translates.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTINST,       0x34a
  .equ CSR_MTVAL2,       0x34b
  .equ HSTATUS_SPVP,     0x100
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ INSTR_PAGE_FAULT, 12
  .equ LOAD_PAGE_FAULT,  13
  .equ STORE_PAGE_FAULT, 15
  .equ LOAD_GUEST_PAGE_FAULT, 21
  # Implicit read of a VS-stage PTE (RV64)
  .equ PTE_READ_TINST,   0x3000
  # V
  .equ PTR,              0x01
  # V R W X A D
  .equ LEAF_RWX,         0xcf
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  .equ PTE_N,            1 << 63
  .equ CONTROL_VALUE,    0x5a5a1234

  .globl main

main:
  li      t6, 0
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  la      t0, m_trap
  csrw    mtvec, t0

  # Allow the guest accesses to the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # G stage (Sv39x4), gigapages:
  # GPA 0x80000000 -> 0x80000000;
  # GPA 0x40000000 -> 0x80000000 with N = 1 (reserved on a gigapage).
  la      t1, g_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 2)(t1)
  li      t2, PTE_N
  or      t0, t0, t2
  sd      t0, (8 * 1)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_HGATP, t0

  # VS stage (Sv39): VA 0x80000000 -> GPA 0x80000000 (gigapage);
  # VA 0x40000000 -> vs_l1 -> vs_l0, 4 KiB leaves to napot_region:
  # vs_l0[0], VA 0x40000000: N = 1 with PPN[3:0] = 0000 (reserved);
  # vs_l0[16..31], VA 0x40010000: N = 1 with PPN[3:0] = 1000 (64 KiB).
  la      t1, vs_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 2)(t1)
  la      t0, vs_l1
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, PTR
  sd      t0, (8 * 1)(t1)
  la      t1, vs_l1
  la      t0, vs_l0
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, PTR
  sd      t0, 0(t1)
  la      t1, vs_l0
  la      t0, napot_region
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, LEAF_RWX
  li      t2, PTE_N
  or      t0, t0, t2
  sd      t0, 0(t1)
  li      t2, 8 << 10
  or      t0, t0, t2
  addi    t1, t1, 8 * 16
  li      t2, 16
1:
  sd      t0, 0(t1)
  addi    t1, t1, 8
  addi    t2, t2, -1
  bnez    t2, 1b
  la      t1, napot_region
  li      t2, 0x3008
  add     t1, t1, t2
  li      t0, CONTROL_VALUE
  sd      t0, 0(t1)

  la      t1, vs_root
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.gvma
  hfence.vvma

  # VS accesses (SPVP = 1) through the reserved VS-stage leaf.
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  li      a1, 0x40000000

  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 1
  li      t1, LOAD_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 2
  bnez    t4, finish

  li      t3, -1
  hsv.d   zero, (a1)
  li      a0, 3
  li      t1, STORE_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 4
  bnez    t4, finish

  # The valid 64 KiB page translates.
  li      a1, 0x40013008
  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 5
  li      t1, -1
  bne     t3, t1, finish
  li      a0, 6
  li      t1, CONTROL_VALUE
  bne     a2, t1, finish

  # VS-mode fetch through the reserved VS-stage leaf.
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrs    mstatus, t0
  li      t0, 0x40000000
  csrw    mepc, t0
  la      t6, vs_done
  li      t3, -1
  mret

vs_done:
  li      a0, 7
  li      t1, INSTR_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 8
  bnez    t4, finish

  # VS-stage root at GPA vs_root - 0x40000000, which the G stage maps
  # through the reserved gigapage: the walk faults on its first read.
  la      t1, vs_root
  li      t0, 0x40000000
  sub     t0, t1, t0
  srli    t0, t0, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.vvma
  li      a1, 0x80000000

  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 9
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 10
  beqz    t4, finish
  li      a0, 11
  li      t1, PTE_READ_TINST
  bne     s1, t1, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Records mcause in t3, mtval2 in t4 and mtinst in s1. Continues in
  # M-mode at t6 when t6 is not zero, else after the trapping
  # instruction.
  .align 2
m_trap:
  csrr    t3, mcause
  csrr    t4, CSR_MTVAL2
  csrr    s1, CSR_MTINST
  beqz    t6, 1f
  csrw    mepc, t6
  li      t5, MSTATUS_MPP_MASK
  csrs    mstatus, t5
  li      t5, MSTATUS_MPV
  csrc    mstatus, t5
  li      t6, 0
  mret
1:
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret

  .section .data
  .align 16
napot_region:
  .fill 8192, 8, 0
  .align 14
g_root:
  .fill 2048, 8, 0
  .align 12
vs_root:
  .fill 512, 8, 0
vs_l1:
  .fill 512, 8, 0
vs_l0:
  .fill 512, 8, 0
