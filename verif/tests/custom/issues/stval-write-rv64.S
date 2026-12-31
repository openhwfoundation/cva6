# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# stval is a read-write register. Writes to it must not raise an exception,
# also when TvalEn = 0 makes it read-only zero.
#
# CSRW, CSRS, CSRC and CSRRW on stval run in M-mode, then in S-mode. After
# each write, stval must read either zero or the value written.
#
# Exit codes: 0 pass, 2 trap in M-mode, 3 trap in S-mode, 4 wrong value
# in M-mode, 5 wrong value in S-mode.

  .section .text
  .align 2

  .equ MSTATUS_MPP_MASK, 0x00001800
  .equ MSTATUS_MPP_S,    0x00000800
  .equ CAUSE_ECALL_S,    9

  .globl main

# Read stval into t1: it must be zero or \expected.
.macro CHECK_STVAL expected
  csrr    t1, stval
  beqz    t1, 1f
  li      t2, \expected
  bne     t1, t2, fail_value
1:
.endm

.macro STVAL_WRITES
  li      t0, 0x5a0
  csrw    stval, t0
  CHECK_STVAL 0x5a0
  li      t0, 0x00f
  csrs    stval, t0
  CHECK_STVAL 0x5af
  li      t0, 0x0a0
  csrc    stval, t0
  CHECK_STVAL 0x50f
  li      t0, 0x123
  csrrw   t1, stval, t0
  CHECK_STVAL 0x123
.endm

main:
  # s0 = 0 in M-mode, 1 in S-mode.
  li      s0, 0
  la      t0, trap_handler
  csrw    mtvec, t0
  csrw    medeleg, zero
  csrw    mideleg, zero
  csrw    satp, zero
  sfence.vma

  # Allow S-mode to execute the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0
  fence

  STVAL_WRITES

  # Enter S-mode.
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  la      t0, s_entry
  csrw    mepc, t0
  mret

s_entry:
  li      s0, 1
  STVAL_WRITES
  ecall

  .align 2
trap_handler:
  csrr    t0, mcause
  li      t1, CAUSE_ECALL_S
  bne     t0, t1, fail_trap
  beqz    s0, fail_trap

pass:
  li      a0, 0
  j       finish

fail_trap:
  addi    a0, s0, 2
  j       finish

fail_value:
  addi    a0, s0, 4

finish:
  jal     exit
