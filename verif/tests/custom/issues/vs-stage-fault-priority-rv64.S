# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test for CVA6 issue #3873.
#
# Under two-stage translation, a VS-stage page fault comes before the
# G-stage translation of the guest physical address of the leaf. Each
# access below fails at the VS stage and also faults at the G stage. It
# must raise a page fault with mtval2 = 0, not a guest-page fault.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_VSSTATUS,     0x200
  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTVAL2,       0x34b
  .equ HSTATUS_SPVP,     0x100
  .equ SSTATUS_SUM,      0x40000
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ INSTR_PAGE_FAULT, 12
  .equ LOAD_PAGE_FAULT,  13
  .equ STORE_PAGE_FAULT, 15
  # V R W X A D
  .equ LEAF_RWX,         0xcf
  # V R X U A D
  .equ LEAF_RXU,         0xdb
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  # V R U A D
  .equ LEAF_RU,          0xd3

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
  # GPA 0x80000000 -> 0x80000000, readable, writable and executable;
  # GPA 0x100000000 -> 0x80000000, readable only;
  # GPA 0xc0000000 is not mapped.
  la      t1, g_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 2)(t1)
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RU
  sd      t0, (8 * 4)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_HGATP, t0

  # VS stage (Sv39), gigapages:
  # VA 0x40000000 -> GPA 0xc0000000, without U;
  # VA 0x80000000 -> GPA 0x80000000, without U (code run in VS-mode);
  # VA 0xc0000000 -> misaligned superpage with a GPA above 2^41;
  # VA 0x100000000 -> GPA 0x100000000, with U.
  la      t1, vs_root
  li      t0, ((0xc0000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 1)(t1)
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 2)(t1)
  li      t0, (((1 << 29) | 1) << 10) | LEAF_RWX
  sd      t0, (8 * 3)(t1)
  li      t0, ((0x100000000 >> 12) << 10) | LEAF_RXU
  sd      t0, (8 * 4)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.gvma
  hfence.vvma

  # VU access (SPVP = 0) to a page without U.
  li      t0, HSTATUS_SPVP
  csrc    CSR_HSTATUS, t0
  li      a1, 0x40000000

  li      t3, -1
  hlv.w   a2, (a1)
  li      a0, 1
  li      t1, LOAD_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 2
  bnez    t4, finish

  li      t3, -1
  hsv.w   zero, (a1)
  li      a0, 3
  li      t1, STORE_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 4
  bnez    t4, finish

  # VS access (SPVP = 1) to a misaligned superpage.
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  li      a1, 0xc0000000

  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 5
  li      t1, LOAD_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 6
  bnez    t4, finish

  # VS-mode fetch from a page with U, after a VS-mode load from it
  # (vsstatus.SUM = 1) put its translation in the TLB. The G stage
  # allows the load but not the fetch.
  li      t0, SSTATUS_SUM
  csrs    CSR_VSSTATUS, t0
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrs    mstatus, t0
  la      t0, vs_entry
  csrw    mepc, t0
  la      t6, vs_done
  li      t3, -1
  mret

vs_entry:
  # The same code through the page with U.
  la      a1, vs_entry
  li      t0, 0x80000000
  add     a1, a1, t0
  lbu     a2, 0(a1)
  jalr    zero, 0(a1)

vs_done:
  li      a0, 7
  li      t1, INSTR_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 8
  bnez    t4, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Records mcause in t3 and mtval2 in t4. Continues in M-mode at t6
  # when t6 is not zero, else after the trapping instruction.
  .align 2
m_trap:
  csrr    t3, mcause
  csrr    t4, CSR_MTVAL2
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
  .align 14
g_root:
  .fill 2048, 8, 0
  .align 12
vs_root:
  .fill 512, 8, 0
