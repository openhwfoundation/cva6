# Copyright 2026 Juhyeong Kim
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# An HLV issued directly behind an HLVX to the same page, or the other way
# round, must be checked with its own permission while the first one waits
# for its address translation: HLV needs R, HLVX needs X. In each of the
# four cases the first access is allowed and the second one must fault.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,  0x600
  .equ CSR_HEDELEG,  0x602
  .equ CSR_HGATP,    0x680
  .equ CSR_VSATP,    0x280
  .equ CSR_VSSTATUS, 0x200
  .equ HSTATUS_HU,   0x200
  .equ HSTATUS_SPVP, 0x100
  .equ MSTATUS_MPP,  0x1800
  .equ MSTATUS_MXR,  0x80000
  .equ MODE_SV39,    0x8000000000000000
  .equ RAM,          0x80000000
  .equ GIGA,         0x40000000
  .equ VALUE,        0x0123456789abcdef
  .equ VALUE_W,      0x89abcdef
  .equ OLD,          0x5555
  .equ PTE_RW,       0xd7            # D A U W R V
  .equ PTE_X,        0xd9            # D A U X V
  .equ PTE_RWX,      0xdf            # D A U X W R V

  # NUM: case, MODE: 0 U, 1 HS, 3 M, GVA: guest virtual gigapage of data,
  # FIRST/WANT1: first access and its data, SECOND/CAUSE: second access and
  # the exception that it must raise.
  .macro CASE num, mode, gva, first, want1, second, cause
  hfence.vvma
  hfence.gvma
  li      a4, RAM
  la      a5, data
  sub     a5, a5, a4
  li      a4, \gva * GIGA
  add     a5, a5, a4
  li      s0, 0                      # number of traps
  li      s1, 0                      # mcause of the last one
  li      a2, OLD
  li      a3, OLD
  li      t0, MSTATUS_MPP
  csrc    mstatus, t0
  li      t0, \mode << 11
  csrs    mstatus, t0
  la      t0, 1f
  csrw    mepc, t0
  mret
  .balign 8
1:
  \first  a2, (a5)
  \second a3, (a5)
  fence
  li      s2, 1                      # ask the handler for M-mode
  ecall
  li      a0, \num * 4 + 1           # the first access gives its data
  li      t0, \want1
  bne     a2, t0, finish
  li      a0, \num * 4 + 2           # one trap, with the right cause
  li      t0, 1
  bne     s0, t0, finish
  li      t0, \cause
  bne     s1, t0, finish
  li      a0, \num * 4 + 3           # the second access gives no data
  li      t0, OLD
  bne     a3, t0, finish
  .endm

  .globl main

main:
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  la      t0, m_trap
  csrw    mtvec, t0
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0
  li      t0, MSTATUS_MXR
  csrc    mstatus, t0
  csrw    CSR_VSSTATUS, zero
  csrw    satp, zero

  # G stage: gigapages 0 to 2 map to RAM as RW, RWX and X.
  la      t1, g_root
  li      t0, ((RAM >> 12) << 10) | PTE_RW
  sd      t0, 0(t1)
  li      t0, ((RAM >> 12) << 10) | PTE_RWX
  sd      t0, 8(t1)
  li      t0, ((RAM >> 12) << 10) | PTE_X
  sd      t0, 16(t1)
  # VS stage: gigapage 0 X -> 1, 1 RW -> 1, 2 X -> 2, 3 RWX -> 0.
  la      t2, vs_root
  li      t0, ((GIGA >> 12) << 10) | PTE_X
  sd      t0, 0(t2)
  li      t0, ((GIGA >> 12) << 10) | PTE_RW
  sd      t0, 8(t2)
  li      t0, ((2 * GIGA >> 12) << 10) | PTE_X
  sd      t0, 16(t2)
  li      t0, PTE_RWX
  sd      t0, 24(t2)

  li      t3, MODE_SV39
  srli    t0, t1, 12
  or      t0, t0, t3
  csrw    CSR_HGATP, t0
  li      t0, GIGA
  sub     t2, t2, t0                 # guest physical address of vs_root
  srli    t0, t2, 12
  or      t0, t0, t3
  csrw    CSR_VSATP, t0
  li      t0, HSTATUS_SPVP
  csrc    CSR_HSTATUS, t0
  li      t0, HSTATUS_HU
  csrs    CSR_HSTATUS, t0

  li      s3, 2                      # the second time with a warm I-cache
again:
  .option push
  .option norvc
  CASE 1, 3, 2, hlvx.wu, VALUE_W, hlv.d,   13   # M, both stages X only
  CASE 2, 0, 0, hlvx.wu, VALUE_W, hlv.d,   13   # U, VS stage X only
  CASE 3, 1, 1, hlv.d,   VALUE,   hlvx.wu, 13   # HS, VS stage without X
  CASE 4, 1, 3, hlv.d,   VALUE,   hlvx.wu, 21   # HS, G stage without X
  .option pop
  addi    s3, s3, -1
  bnez    s3, again

  li      a0, 0
finish:
  jal     exit

  # Counts the trap, records mcause and skips the instruction. An ecall
  # with s2 = 1 returns in M-mode and is not counted.
  .align 2
m_trap:
  bnez    s2, 1f
  addi    s0, s0, 1
  csrr    s1, mcause
  j       2f
1:
  li      s2, 0
  li      t6, MSTATUS_MPP
  csrs    mstatus, t6
2:
  csrr    t6, mepc
  addi    t6, t6, 4
  csrw    mepc, t6
  mret

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
  .align 12
vs_root:
  .fill 512, 8, 0
data:
  .dword VALUE
