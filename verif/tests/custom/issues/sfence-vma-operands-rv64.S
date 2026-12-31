# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# SFENCE.VMA invalidates the cached translations selected by its own
# operands. With rs1 = x0 it invalidates them for all addresses, with
# rs2 = x0 for all address spaces.
#
# In S-mode under Sv39, a load caches the translation of VA to page A. The
# leaf PTE then points to page B, and SFENCE.VMA x0, x0 or SFENCE.VMA VA, x0
# follows, directly followed by an instruction with nonzero operands. The
# next load of VA must return the word of page B. Before the fence come 0
# to 3 ALU instructions, or 0 to 2 ALU instructions and a branch that is
# not taken, with the fence at two alignments. This moves the instructions
# around the fence between the issue ports of a dual-issue core. The whole
# sequence runs twice.
#
# Exit codes: 0 pass, 1 to 14 stale translation after SFENCE.VMA x0, x0,
# 15 to 28 the same after SFENCE.VMA VA, x0, 29 wrong word before the
# fence, 30 unexpected trap.

  .section .text
  # Fixed instruction sizes and addresses for the alignments below.
  .option norvc
  .option norelax
  .align 2

  .equ MSTATUS_MPP_MASK, 0x00001800
  .equ MSTATUS_MPP_S,    0x00000800
  .equ CAUSE_ECALL_S,    9
  .equ VA,               0x40000000
  .equ PTE_TABLE,        0x01
  .equ PTE_DATA,         0xc7
  .equ PTE_CODE,         0xcf
  .equ WORD_A,           0x5a5a
  .equ WORD_B,           0xb4b4

  .globl main

# Map VA to page A and cache the translation, map it to page B, then run
# \nalu ALU instructions, \nbr branches, the fence at \off modulo 16 and an
# instruction whose operands are nonzero. Exit with \code if the next load
# of VA does not see page B.
.macro CHECK_FENCE code, nalu, nbr, off, rs1
  sd      s3, 0(s0)
  sfence.vma
  ld      t0, 0(s1)
  li      t1, WORD_A
  bne     t0, t1, fail_before
  sd      s4, 0(s0)
  .balign 16
  .rept   (\off / 4 + 3 - \nalu - \nbr) % 4
  nop
  .endr
  # This CSR write flushes the pipeline.
  csrs    sstatus, s5
  .if \nalu >= 1
  li      t4, 1
  .endif
  .if \nalu >= 2
  li      t5, 2
  .endif
  .if \nalu >= 3
  li      t6, 3
  .endif
  .if \nbr
  bnez    zero, s_exit
  .endif
  sfence.vma \rs1, x0
  lui     t3, 0x36
  ld      t0, 0(s1)
  li      t1, WORD_B
  li      a0, \code
  bne     t0, t1, s_exit
.endm

# The seven sequences before the fence at the alignment \off, from \code.
.macro CHECK_SEQUENCES code, off, rs1
  CHECK_FENCE (\code + 0), 0, 0, \off, \rs1
  CHECK_FENCE (\code + 1), 1, 0, \off, \rs1
  CHECK_FENCE (\code + 2), 2, 0, \off, \rs1
  CHECK_FENCE (\code + 3), 3, 0, \off, \rs1
  CHECK_FENCE (\code + 4), 0, 1, \off, \rs1
  CHECK_FENCE (\code + 5), 1, 1, \off, \rs1
  CHECK_FENCE (\code + 6), 2, 1, \off, \rs1
.endm

main:
  la      t0, trap_handler
  csrw    mtvec, t0
  csrw    medeleg, zero
  csrw    mideleg, zero

  # Allow S-mode to access everything.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # Sv39: identity gigapage at 0x80000000 for the test image, and a 4 KiB
  # page at VA through root[1] and l1[0]. s0 holds the address of its leaf.
  la      t0, root
  li      t1, (0x80000000 >> 2) | PTE_CODE
  sd      t1, 16(t0)
  la      t1, l1
  srli    t2, t1, 2
  ori     t2, t2, PTE_TABLE
  sd      t2, 8(t0)
  la      s0, l0
  srli    t2, s0, 2
  ori     t2, t2, PTE_TABLE
  sd      t2, 0(t1)
  la      t1, page_a
  srli    s3, t1, 2
  ori     s3, s3, PTE_DATA
  la      t1, page_b
  srli    s4, t1, 2
  ori     s4, s4, PTE_DATA
  li      s1, VA
  # sstatus.SPIE, written to flush the pipeline.
  li      s5, 0x20

  srli    t0, t0, 12
  li      t1, 8 << 60
  or      t0, t0, t1
  csrw    satp, t0
  sfence.vma

  # Enter S-mode.
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  la      t0, s_entry
  csrw    mepc, t0
  mret

s_entry:
  li      s2, 2
s_loop:
  CHECK_SEQUENCES 1, 0, x0
  CHECK_SEQUENCES 8, 8, x0
  CHECK_SEQUENCES 15, 0, s1
  CHECK_SEQUENCES 22, 8, s1
  addi    s2, s2, -1
  bnez    s2, s_loop
  li      a0, 0
  j       s_exit

fail_before:
  li      a0, 29

# Return to M-mode with the exit code in a0.
s_exit:
  ecall

  .align 2
trap_handler:
  csrr    t0, mcause
  li      t1, CAUSE_ECALL_S
  beq     t0, t1, finish
  li      a0, 30

finish:
  jal     exit

  .data
  .align 12
root:
  .zero   4096
l1:
  .zero   4096
l0:
  .zero   4096
page_a:
  .dword  WORD_A
  .zero   4088
page_b:
  .dword  WORD_B
  .zero   4088
