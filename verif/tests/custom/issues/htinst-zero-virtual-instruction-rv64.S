# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test for the htinst part of CVA6 issue #3496.
#
# Virtual-instruction traps taken into HS-mode must not write transformed
# standard instructions to htinst.

  .section .text
  .align 2

  .equ MSTATUS_MPP_MASK,          0x00001800
  .equ MSTATUS_MPP_S,             0x00000800
  .equ MSTATUS_MPV,               0x0000008000000000
  .equ CAUSE_VIRTUAL_INSTRUCTION, 22

  .globl main

main:
  # Keep the test in bare translation modes.
  csrw    satp, zero
  csrw    vsatp, zero
  csrw    hgatp, zero
  sfence.vma

  # Delegate the virtual-instruction exception to HS-mode.
  li      t0, 1 << CAUSE_VIRTUAL_INSTRUCTION
  csrw    medeleg, t0
  csrw    mideleg, zero
  la      t0, hs_trap
  csrw    stvec, t0

  # Allow lower privilege modes to execute the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0
  fence

  # Configure MRET to enter VS-mode: MPP=S and MPV=1.
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrs    mstatus, t0

  la      t0, vs_entry
  csrw    mepc, t0
  mret

vs_entry:
  # HLV.B a0, (x0)
  #
  # HLV is not executable while V=1. HLV.B therefore raises the
  # virtual-instruction exception into HS-mode. Without the fix, htinst
  # gets the transformed HLV.B encoding in place of zero.
  .word   0x60004573

  # The instruction must not complete normally.
  li      a0, 3
  j       finish

  .align 2
hs_trap:
  csrr    t0, scause
  li      t1, CAUSE_VIRTUAL_INSTRUCTION
  bne     t0, t1, fail_cause

  # htinst CSR = 0x64a.
  csrr    t0, 0x64a
  bnez    t0, fail_htinst

pass:
  li      a0, 0
  j       finish

fail_cause:
  li      a0, 1
  j       finish

fail_htinst:
  li      a0, 2

finish:
  jal     exit
