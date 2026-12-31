# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# A load or store in M-mode directly followed by an HLV.D must use the
# physical address of M-mode, whatever the translation of the HLV.D.
# vsatp is Bare. hgatp maps the guest physical address equal to the
# physical address of data to guest_page. The plain access must reach
# data and the HLV.D must read guest_page. Plain accesses that take the
# G stage by mistake reach guest_page instead. HLV.D instructions that
# skip it by mistake read data instead. Each case also checks an HLV.D
# whose guest physical address has no G-stage mapping: the load or store
# before it must complete first. The last case checks that an HLV.D
# issued while a load waits for an older store keeps its own
# translation.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ HSTATUS_SPVP,     0x100
  .equ HGATP_SV39X4,     0x8000000000000000
  .equ PTE_LEAF,         0xdf
  .equ PTE_NEXT,         0x01
  .equ LOAD_GUEST_PAGE_FAULT, 21
  # Guest physical address with no G-stage mapping.
  .equ GPA_UNMAPPED,     0xc0000000
  .equ VALUE,            0x0123456789abcdef
  .equ STORED,           0x1122334455667788
  .equ GUEST,            0x0fedcba987654321

  .globl main

main:
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  csrw    CSR_VSATP, zero
  la      t0, m_trap
  csrw    mtvec, t0
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # G stage: GPA(data) -> guest_page through g_l1 and g_l0.
  la      a4, data
  la      t1, g_root
  srli    t2, a4, 30
  slli    t2, t2, 3
  add     t1, t1, t2
  la      t0, g_l1
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, PTE_NEXT
  sd      t0, 0(t1)
  la      t1, g_l1
  srli    t2, a4, 21
  andi    t2, t2, 0x1ff
  slli    t2, t2, 3
  add     t1, t1, t2
  la      t0, g_l0
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, PTE_NEXT
  sd      t0, 0(t1)
  la      t1, g_l0
  srli    t2, a4, 12
  andi    t2, t2, 0x1ff
  slli    t2, t2, 3
  add     t1, t1, t2
  la      t0, guest_page
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, PTE_LEAF
  sd      t0, 0(t1)
  la      t1, g_root
  srli    t0, t1, 12
  li      t2, HGATP_SV39X4
  or      t0, t0, t2
  csrw    CSR_HGATP, t0
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  hfence.gvma
  hfence.vvma

  la      a4, data
  li      a5, GPA_UNMAPPED
  li      s10, STORED
  li      s11, VALUE
  li      s9, GUEST
  # Warm the DTLB with both translations.
  ld      a2, 0(a4)
  hlv.d   a3, (a4)
  fence

  .option push
  .option norvc
  # Load, then HLV.D to RAM.
  li      a2, 0
  ld      a2, 0(a4)
  hlv.d   a3, (a4)
  li      a0, 1
  bne     a2, s11, finish
  li      a0, 2
  bne     a3, s9, finish

  # Store, then HLV.D to RAM.
  li      a3, 0
  sd      s10, 8(a4)
  hlv.d   a3, (a4)
  li      a0, 3
  ld      t0, 8(a4)
  bne     t0, s10, finish
  li      a0, 4
  bne     a3, s9, finish
  sd      zero, 8(a4)

  # Load, then HLV.D with a guest-page fault.
  li      a2, 0
  li      t3, -1
  ld      a2, 0(a4)
  hlv.d   a3, (a5)
  li      a0, 5
  bne     a2, s11, finish
  li      a0, 6
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     t3, t1, finish

  # Store, then HLV.D with a guest-page fault.
  li      t3, -1
  sd      s10, 8(a4)
  hlv.d   a3, (a5)
  li      a0, 7
  ld      t0, 8(a4)
  bne     t0, s10, finish
  li      a0, 8
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     t3, t1, finish

  # Store, load of the same address (it waits for the store), then
  # HLV.D.
  li      t3, -1
  li      a3, 0
  sd      s10, 16(a4)
  ld      a2, 16(a4)
  hlv.d   a3, (a4)
  li      a0, 9
  bgez    t3, finish
  li      a0, 10
  bne     a2, s10, finish
  li      a0, 11
  bne     a3, s9, finish
  # guest_page was not written.
  la      t0, guest_page
  li      a0, 12
  ld      t1, 8(t0)
  bnez    t1, finish
  ld      t1, 16(t0)
  bnez    t1, finish
  .option pop

pass:
  li      a0, 0
finish:
  jal     exit

  # Records mcause in t3 and skips the trapping instruction.
  .align 2
m_trap:
  csrr    t3, mcause
  csrr    t0, mepc
  addi    t0, t0, 4
  csrw    mepc, t0
  mret

  .section .data
  # The Sv39x4 root table is 16 KiB and 16 KiB aligned.
  .align 14
g_root:
  .fill 2048, 8, 0
g_l1:
  .fill 512, 8, 0
g_l0:
  .fill 512, 8, 0
data:
  .dword VALUE
  .dword 0
  .dword 0
  .align 12
guest_page:
  .dword GUEST
  .dword 0
  .dword 0
