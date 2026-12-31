# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test: an interrupt sets GVA and htval/mtval2 to zero.
#
# An interrupt is taken on an instruction that would raise an exception
# from V = 1: an ebreak, then a fetch guest-page fault. The interrupt
# must not keep the GVA bit or the guest physical address of that
# exception. Both an interrupt into HS-mode (VSSI with hideleg clear)
# and one into M-mode (SSI with mideleg clear) are checked, each taken
# from V=1.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HIDELEG,      0x603
  .equ CSR_HVIP,         0x645
  .equ CSR_HTVAL,        0x643
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTVAL2,       0x34b
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ MSTATUS_GVA,      0x4000000000
  .equ HSTATUS_GVA,      0x40
  .equ HSTATUS_SPV,      0x80
  .equ MSTATUS_MIE,      0x8
  .equ MIP_SSIP,         0x2
  .equ MIP_VSSIP,        0x4
  .equ IRQ_S_SOFT,       0x8000000000000001
  .equ IRQ_VS_SOFT,      0x8000000000000002
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  # Guest physical address that the G stage does not map
  .equ UNMAPPED_GPA,     0xc0000000

  .globl main

main:
  li      t6, 0
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  csrw    mideleg, zero
  csrw    CSR_HIDELEG, zero
  csrw    mie, zero
  la      t0, m_trap
  csrw    mtvec, t0
  la      t0, hs_trap
  csrw    stvec, t0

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
  csrw    CSR_VSATP, zero
  hfence.gvma
  hfence.vvma

  # VSSI into HS-mode at an ebreak in VS-mode.
  li      a0, 1
  la      a1, vs_ebreak
  jal     ra, enter_vssi
  # VSSI into HS-mode at a fetch guest-page fault in VS-mode.
  li      a0, 5
  li      a1, UNMAPPED_GPA
  jal     ra, enter_vssi
  # SSI into M-mode at an ebreak in VS-mode.
  li      a0, 9
  la      a1, vs_ebreak
  jal     ra, enter_ssi
  # SSI into M-mode at a fetch guest-page fault in VS-mode.
  li      a0, 13
  li      a1, UNMAPPED_GPA
  jal     ra, enter_ssi

pass:
  li      a0, 0

finish:
  jal     exit

  # Pends VSSI, enters VS-mode at a1 and checks the trap into HS-mode
  # (s2 = scause, s3 = hstatus, s4 = htval). Checks a0 to a0 + 3.
enter_vssi:
  li      s2, -1
  li      s3, -1
  li      s4, -1
  la      t6, 1f
  csrci   mstatus, MSTATUS_MIE
  li      t0, MIP_VSSIP
  csrs    mie, t0
  csrs    CSR_HVIP, t0
  csrw    mepc, a1
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs    mstatus, t0
  mret
1:
  li      t0, MIP_VSSIP
  csrc    mie, t0
  csrc    CSR_HVIP, t0
  li      t1, IRQ_VS_SOFT
  bne     s2, t1, finish
  addi    a0, a0, 1
  andi    t0, s3, HSTATUS_SPV
  beqz    t0, finish
  addi    a0, a0, 1
  andi    t0, s3, HSTATUS_GVA
  bnez    t0, finish
  addi    a0, a0, 1
  bnez    s4, finish
  ret

  # Pends SSI, enters VS-mode at a1 and checks the trap into M-mode
  # (t3 = mcause, s1 = mstatus, t4 = mtval2). Checks a0 to a0 + 3.
enter_ssi:
  li      t3, -1
  li      t4, -1
  li      s1, -1
  la      t6, 1f
  csrci   mstatus, MSTATUS_MIE
  li      t0, MIP_SSIP
  csrs    mie, t0
  csrs    mip, t0
  csrw    mepc, a1
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs    mstatus, t0
  mret
1:
  li      t0, MIP_SSIP
  csrc    mie, t0
  csrc    mip, t0
  li      t1, IRQ_S_SOFT
  bne     t3, t1, finish
  addi    a0, a0, 1
  li      t0, MSTATUS_MPV
  and     t0, s1, t0
  beqz    t0, finish
  addi    a0, a0, 1
  li      t0, MSTATUS_GVA
  and     t0, s1, t0
  bnez    t0, finish
  addi    a0, a0, 1
  bnez    t4, finish
  ret

vs_ebreak:
  ebreak
  j       vs_ebreak

  # Records scause in s2, hstatus in s3 and htval in s4, clears the
  # pending VSSI, then returns to M-mode with an ecall.
  .align 2
hs_trap:
  csrr    s2, scause
  csrr    s3, CSR_HSTATUS
  csrr    s4, CSR_HTVAL
  li      t0, MIP_VSSIP
  csrc    CSR_HVIP, t0
  ecall

  # Records mcause in t3, mtval2 in t4 and mstatus in s1, except for
  # the ecall from HS-mode. Continues in M-mode at t6.
  .align 2
m_trap:
  csrr    t5, mcause
  addi    t5, t5, -9
  beqz    t5, 1f
  csrr    t3, mcause
  csrr    t4, CSR_MTVAL2
  csrr    s1, mstatus
1:
  li      t5, MIP_SSIP
  csrc    mip, t5
  csrw    mepc, t6
  li      t5, MSTATUS_MPP_MASK
  csrs    mstatus, t5
  li      t5, MSTATUS_MPV
  csrc    mstatus, t5
  mret

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
