# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# An access issued while the HLV or HLVX before it waits for its address
# translation must keep its own kind: HLV, HLVX or plain. hgatp is
# Sv39x4: guest physical gigapage 0 maps to RAM without X, gigapage 1
# maps to RAM with X, and gigapage 2, where RAM is in M-mode, is not
# mapped. A plain access run as an HLV then takes a guest-page fault. An
# HLV run as a plain access reads the guest physical address as a
# physical one.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,  0x600
  .equ CSR_HEDELEG,  0x602
  .equ CSR_HGATP,    0x680
  .equ CSR_VSATP,    0x280
  .equ HSTATUS_SPVP, 0x100
  .equ HGATP_SV39X4, 0x8000000000000000
  .equ RAM,          0x80000000
  .equ GIGA1,        0x40000000
  .equ VALUE,        0x0123456789abcdef
  .equ VALUE2,       0x0fedcba987654321
  .equ STORED,       0x1122334455667788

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

  la      t1, g_root
  li      t0, ((RAM >> 12) << 10) | 0xd7
  sd      t0, 0(t1)
  li      t0, ((RAM >> 12) << 10) | 0xdf
  sd      t0, 8(t1)
  srli    t0, t1, 12
  li      t2, HGATP_SV39X4
  or      t0, t0, t2
  csrw    CSR_HGATP, t0
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0

  la      a4, data
  la      a5, data2
  li      t0, GIGA1
  sub     a5, a5, t0          # gigapage-1 GPA of data2
  la      a6, xdata
  sub     a6, a6, t0          # gigapage-1 GPA of xdata (X)
  la      a7, data2
  li      t0, RAM
  sub     a7, a7, t0          # gigapage-0 GPA of data2 (no X)
  li      s10, STORED
  li      s11, VALUE
  li      s9, VALUE2

  .option push
  .option norvc
  # Cold HLV.D, then a plain load.
  hfence.gvma
  li      t3, -1
  li      a2, 0
  hlv.d   a3, (a5)
  ld      a2, 0(a4)
  li      a0, 1
  bgez    t3, trapped
  li      a0, 2
  bne     a2, s11, finish
  li      a0, 3
  bne     a3, s9, finish

  # Cold HLV.D, then a plain store.
  hfence.gvma
  li      t3, -1
  hlv.d   a3, (a5)
  sd      s10, 8(a4)
  li      a0, 4
  bgez    t3, trapped
  li      a0, 5
  ld      t0, 8(a4)
  bne     t0, s10, finish

  # Cold HLVX.HU, then an HLV.D of a page without X.
  hfence.gvma
  li      t3, -1
  li      a3, 0
  hlvx.hu a2, (a6)
  hlv.d   a3, (a7)
  li      a0, 6
  bgez    t3, trapped
  li      a0, 7
  bne     a3, s9, finish

  .option pop

pass:
  li      a0, 0
  j       finish
  # A trap: a0 = check number | (mcause + 1) << 8
trapped:
  addi    t1, t3, 1
  slli    t1, t1, 8
  or      a0, a0, t1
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

  .align 4
xdata:
  .half   0x1234
  .half   0

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
data:
  .dword VALUE
  .dword 0
  .dword 0
  .align 6
data2:
  .dword VALUE2
