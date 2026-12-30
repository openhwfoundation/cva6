# Copyright 2026 Flavien Solt
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Body of the load_bus_error_gva_* tests. The including test selects
# the load with GVA_CASE:
#   case 1: HLV.D in M-mode, trap to M-mode;
#   case 2: load in VS-mode, trap to M-mode;
#   case 3: load in VS-mode, the fault delegated to HS-mode.
# The load reads load_err_word, with vsatp and hgatp Bare. The OBI
# testbench answers only the first load of that word with an error.
# Each test therefore makes one such load. The load is the first
# instruction after an mret: no older instruction can then flush it
# and use up that one response. The trap must be a load access fault
# with the guest virtual address in mtval (or stval). mstatus.GVA (or
# hstatus.GVA) must be set. mtval2 and mtinst (or htval and htinst)
# must be zero. The HLV.D to RAM at the end must not trap.
#
# Requires the OBI testbench and the H extension.

#if GVA_CASE < 1 || GVA_CASE > 3
#error "GVA_CASE must be 1, 2 or 3"
#endif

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
  li      t0, HSTATUS_GVA
  csrc    CSR_HSTATUS, t0
  li      t0, MSTATUS_GVA
  csrc    mstatus, t0
#if GVA_CASE == 3
  li      t0, 1 << LOAD_ACCESS_FAULT
  csrw    medeleg, t0
#endif
  la      a1, load_err_word
  li      t3, -1
  li      s3, -1
  la      t6, load_done
  j       enter

load_done:
  csrw    medeleg, zero
#if GVA_CASE == 3
  li      a0, 1
  li      t1, LOAD_ACCESS_FAULT
  bne     s3, t1, finish
  li      a0, 2
  bne     s4, a1, finish
  li      a0, 3
  andi    t0, s6, HSTATUS_GVA
  beqz    t0, finish
  li      a0, 4
  bnez    s5, finish
  li      a0, 5
  bnez    s7, finish
#else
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
#endif

  # HLV.D to RAM.
  la      a1, data
  li      t3, -1
  hlv.d   a2, (a1)
  li      a0, 6
  li      t1, -1
  bne     t3, t1, finish
  li      a0, 7
  ld      t1, 0(a1)
  bne     a2, t1, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Load under test, entered through the mret of enter.
entry:
#if GVA_CASE == 1
  hlv.d   a2, (a1)
  # Not reached when the load traps.
  j       load_done
#else
  ld      a2, 0(a1)
  # Not reached when the load traps.
  ecall
#endif

  # Returns to entry, in M-mode for case 1 and in VS-mode otherwise.
  # No load follows the mret.
enter:
#if GVA_CASE == 1
  li      t0, MSTATUS_MPP_MASK
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrc    mstatus, t0
#else
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs    mstatus, t0
#endif
  la      t0, entry
  csrw    mepc, t0
  mret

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
