# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test: guest-page fault on a guest physical address wider
# than Sv39x4 allows.
#
# A VS-stage leaf maps a guest physical address with bit 41 set, then
# the VS root table itself sits at such an address. Each access raises
# a guest-page fault. mtval2 must hold zero or the faulting address
# shifted right by 2 bits, not a truncated other address.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTVAL2,       0x34b
  .equ HSTATUS_SPVP,     0x100
  .equ LOAD_GUEST_PAGE_FAULT,  21
  .equ STORE_GUEST_PAGE_FAULT, 23
  # V R W X A D
  .equ LEAF_RWX,         0xcf
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  # PPN of the VS leaf: bit 41 of the guest physical address and 0x80000000
  .equ OUT_PPN,          (1 << 29) | (0x80000000 >> 12)
  .equ OUT_GPA_SHIFTED,  OUT_PPN << 10

  .globl main

main:
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  la      t0, m_trap
  csrw    mtvec, t0

  # Allow the guest accesses to the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # G stage (Sv39x4): only the gigapage of the test image, identity.
  la      t1, g_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 2)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_HGATP, t0

  # VS stage (Sv39): VA 0x40000000 -> gigapage at the out-of-range GPA.
  la      t1, vs_root
  li      t0, (OUT_PPN << 10) | LEAF_RWX
  sd      t0, (8 * 1)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.gvma
  hfence.vvma

  # VS access (SPVP = 1).
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  li      a1, 0x40000000
  li      t2, OUT_GPA_SHIFTED

  li      t3, -1
  hlv.w   a2, (a1)
  li      a0, 1
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 2
  beqz    t4, 1f
  bne     t4, t2, finish
1:
  li      t3, -1
  hsv.w   zero, (a1)
  li      a0, 3
  li      t1, STORE_GUEST_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 4
  beqz    t4, 2f
  bne     t4, t2, finish
2:
  # VS root table at a guest physical address with bit 41 set: the
  # implicit access to its PTE raises the guest-page fault.
  la      t1, vs_root
  li      t0, 1
  slli    t0, t0, 41
  or      t1, t1, t0
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.vvma
  addi    t2, t1, 8
  srli    t2, t2, 2

  li      t3, -1
  hlv.w   a2, (a1)
  li      a0, 5
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     t3, t1, finish
  li      a0, 6
  beqz    t4, pass
  bne     t4, t2, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Records mcause in t3 and mtval2 in t4, then skips the instruction.
  .align 2
m_trap:
  csrr    t3, mcause
  csrr    t4, CSR_MTVAL2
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
