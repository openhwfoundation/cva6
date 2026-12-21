# Copyright 2026 Flavien Solt
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Guest loads whose bus response is an error raise a load access fault
# with the guest virtual address in mtval (or stval). mstatus.GVA (or
# hstatus.GVA) must then be set. mtval2 and mtinst (or htval and
# htinst) must be zero. The OBI testbench answers every load of
# load_err_word with an error. vsatp and hgatp are Bare. Three loads
# read load_err_word: HLV.D in M-mode, then loads in VS-mode with the
# fault taken in M-mode or delegated to HS-mode. The HLV.D to RAM at
# the end must not trap.
#
# Requires the OBI testbench and the H extension.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HTVAL,        0x643
  .equ CSR_HTINST,       0x64a
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTINST,       0x34a
  .equ CSR_MTVAL2,       0x34b
  .equ HSTATUS_GVA,      0x40
  .equ HSTATUS_SPVP,     0x100
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ MSTATUS_GVA,      0x4000000000
  .equ LOAD_ACCESS_FAULT, 5

  .globl main

main:
  li      t6, 0
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  csrw    CSR_HGATP, zero
  csrw    CSR_VSATP, zero
  la      t0, m_trap
  csrw    mtvec, t0
  la      t0, hs_trap
  csrw    stvec, t0

  # Allow the accesses of the lower privilege modes.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0
  hfence.gvma
  hfence.vvma

  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  la      a1, load_err_word

  # HLV.D in M-mode.
  li      t0, MSTATUS_GVA
  csrc    mstatus, t0
  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 1
  li      t1, LOAD_ACCESS_FAULT
  bne     t3, t1, finish
  li      a0, 2
  bne     t4, a1, finish
  li      a0, 3
  li      t1, MSTATUS_GVA
  and     t0, s1, t1
  beqz    t0, finish
  li      a0, 4
  bnez    t5, finish
  li      a0, 5
  bnez    s2, finish

  # Load in VS-mode.
  li      t0, MSTATUS_GVA
  csrc    mstatus, t0
  la      t6, vs_done
  li      t3, -1
  jal     enter_vs
vs_done:
  li      a0, 6
  li      t1, LOAD_ACCESS_FAULT
  bne     t3, t1, finish
  li      a0, 7
  bne     t4, a1, finish
  li      a0, 8
  li      t1, MSTATUS_GVA
  and     t0, s1, t1
  beqz    t0, finish
  li      a0, 9
  bnez    t5, finish
  li      a0, 10
  bnez    s2, finish

  # Load in VS-mode, the fault delegated to HS-mode.
  li      t0, 1 << LOAD_ACCESS_FAULT
  csrw    medeleg, t0
  li      t0, HSTATUS_GVA
  csrc    CSR_HSTATUS, t0
  la      t6, hs_done
  li      s3, -1
  jal     enter_vs
hs_done:
  csrw    medeleg, zero
  li      a0, 11
  li      t1, LOAD_ACCESS_FAULT
  bne     s3, t1, finish
  li      a0, 12
  bne     s4, a1, finish
  li      a0, 13
  andi    t0, s6, HSTATUS_GVA
  beqz    t0, finish
  li      a0, 14
  bnez    s5, finish
  li      a0, 15
  bnez    s7, finish

  # HLV.D to RAM.
  la      a1, data
  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 16
  li      t1, -1
  bne     t3, t1, finish
  li      a0, 17
  ld      t1, 0(a1)
  bne     a2, t1, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Enters VS-mode at vs_entry.
enter_vs:
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs    mstatus, t0
  la      t0, vs_entry
  csrw    mepc, t0
  mret

vs_entry:
  ld      a2, 0(a1)
  # Not reached when the load traps.
  ecall

  # Records scause in s3, stval in s4, htval in s5, hstatus in s6 and
  # htinst in s7, then returns to M-mode through an ecall.
  .align 2
hs_trap:
  csrr    s3, scause
  csrr    s4, stval
  csrr    s5, CSR_HTVAL
  csrr    s6, CSR_HSTATUS
  csrr    s7, CSR_HTINST
  ecall

  # Records mcause in t3, mtval in t4, mtval2 in t5, mstatus in s1 and
  # mtinst in s2. Continues in M-mode at t6 when t6 is not zero, else
  # after the trapping instruction.
  .align 2
m_trap:
  csrr    t3, mcause
  csrr    t4, mtval
  csrr    t5, CSR_MTVAL2
  csrr    s1, mstatus
  csrr    s2, CSR_MTINST
  beqz    t6, 1f
  csrw    mepc, t6
  li      t2, MSTATUS_MPP_MASK
  csrs    mstatus, t2
  li      t2, MSTATUS_MPV
  csrc    mstatus, t2
  li      t6, 0
  mret
1:
  csrr    t2, mepc
  addi    t2, t2, 4
  csrw    mepc, t2
  mret

  .section .data
  .align 3
  .globl load_err_word
load_err_word:
  .dword  0x1122334455667788
data:
  .dword  0x0123456789abcdef
