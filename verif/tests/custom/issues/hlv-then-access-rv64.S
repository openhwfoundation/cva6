# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# A load in HS-mode directly after an HLV.D of the same virtual address
# must use the translation of HS-mode. satp maps VA_X to hs_page. vsatp
# maps VA_X to the guest physical address equal to the physical address
# of decoy_page, and hgatp maps that guest physical address to
# guest_page. The HLV.D must read guest_page and the load hs_page, with
# 0 to 3 instructions between them, after a warm-up of both.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,  0x600
  .equ CSR_HEDELEG,  0x602
  .equ CSR_HGATP,    0x680
  .equ CSR_VSATP,    0x280
  .equ HSTATUS_SPVP, 0x100
  .equ SV39,         0x8000000000000000
  .equ RAM,          0x80000000
  .equ GIGA1,        0x40000000
  .equ VA_X,         0x200000
  .equ PTE_NEXT,     0x01
  .equ PTE_RWX_AD,   0xcf
  .equ PTE_RW_AD,    0xc7
  .equ PTE_RWXU_AD,  0xdf
  .equ PTE_RWU_AD,   0xd7

  # \tbl[\idx_reg] = PTE to the address in \tgt with \flags
  # (t0, t1 clobbered)
  .macro set_pte tbl, idx_reg, tgt, flags
  srli    t0, \tgt, 12
  slli    t0, t0, 10
  ori     t0, t0, \flags
  la      t1, \tbl
  slli    \idx_reg, \idx_reg, 3
  add     t1, t1, \idx_reg
  sd      t0, 0(t1)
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

  # G-stage: gigapage 1 maps RAM (holds the VS tables at
  # GPA = PA - 1 GiB), gigapage 2 maps only GPA(decoy_page)
  # to guest_page.
  li      t2, 1
  li      t3, RAM
  set_pte g_root, t2, t3, PTE_RWXU_AD
  li      t2, 2
  la      t3, g_l1
  set_pte g_root, t2, t3, PTE_NEXT
  la      t4, decoy_page
  srli    t2, t4, 21
  andi    t2, t2, 511
  la      t3, g_l0
  set_pte g_l1, t2, t3, PTE_NEXT
  srli    t2, t4, 12
  andi    t2, t2, 511
  la      t3, guest_page
  set_pte g_l0, t2, t3, PTE_RWU_AD
  la      t0, g_root
  srli    t0, t0, 12
  li      t1, SV39
  or      t0, t0, t1
  csrw    CSR_HGATP, t0

  # HS: identity gigapage for RAM, VA_X -> hs_page.
  li      t2, 2
  li      t3, RAM
  set_pte s_l2, t2, t3, PTE_RWX_AD
  li      t2, 0
  la      t3, s_l1
  set_pte s_l2, t2, t3, PTE_NEXT
  li      t2, 1
  la      t3, s_l0
  set_pte s_l1, t2, t3, PTE_NEXT
  li      t2, 0
  la      t3, hs_page
  set_pte s_l0, t2, t3, PTE_RW_AD
  la      t0, s_l2
  srli    t0, t0, 12
  li      t1, SV39
  or      t0, t0, t1
  csrw    satp, t0

  # VS (tables read through gigapage 1): VA_X -> GPA numerically equal
  # to PA(decoy_page).
  li      t5, GIGA1
  li      t2, 0
  la      t3, vs_l1
  sub     t3, t3, t5
  set_pte vs_l2, t2, t3, PTE_NEXT
  li      t2, 1
  la      t3, vs_l0
  sub     t3, t3, t5
  set_pte vs_l1, t2, t3, PTE_NEXT
  li      t2, 0
  la      t3, decoy_page
  set_pte vs_l0, t2, t3, PTE_RW_AD
  la      t0, vs_l2
  sub     t0, t0, t5
  srli    t0, t0, 12
  li      t1, SV39
  or      t0, t0, t1
  csrw    CSR_VSATP, t0

  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  sfence.vma
  hfence.gvma
  hfence.vvma

  la      t0, hs_page
  ld      s10, 0(t0)
  la      t0, guest_page
  ld      s11, 0(t0)

  # To HS-mode at hs_code; its ecall comes back to hs_done.
  li      t0, 0x1800
  csrc    mstatus, t0
  li      t0, 0x800
  csrs    mstatus, t0
  la      t0, hs_code
  csrw    mepc, t0
  la      t6, hs_done
  li      t3, -1
  mret

  .option push
  .option norvc
  .align 6
hs_code:
  li      a3, VA_X
  # warm-up
  ld      a2, 0(a3)
  .rept 8
  nop
  .endr
  hlv.d   a2, (a3)
  .rept 8
  nop
  .endr
  # 0 to 3 instructions between the HLV.D and the load
  hlv.d   s2, (a3)
  ld      s3, 0(a3)
  hlv.d   s4, (a3)
  nop
  ld      s5, 0(a3)
  hlv.d   s6, (a3)
  nop
  nop
  ld      s7, 0(a3)
  hlv.d   s8, (a3)
  nop
  nop
  nop
  ld      s9, 0(a3)
  ecall
  .option pop

hs_done:
  li      a0, 1
  bgez    t3, trapped
  li      a0, 2
  bne     s2, s11, finish
  li      a0, 3
  bne     s3, s10, finish
  li      a0, 4
  bne     s4, s11, finish
  li      a0, 5
  bne     s5, s10, finish
  li      a0, 6
  bne     s6, s11, finish
  li      a0, 7
  bne     s7, s10, finish
  li      a0, 8
  bne     s8, s11, finish
  li      a0, 9
  bne     s9, s10, finish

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

  # An ecall continues in M-mode at t6. Any other trap records mcause in
  # t3 and skips the trapping instruction.
  .align 2
m_trap:
  csrr    t4, mcause
  addi    t5, t4, -9
  bnez    t5, 1f
  csrw    mepc, t6
  li      t5, 0x1800
  csrs    mstatus, t5
  mret
1:
  mv      t3, t4
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
  .align 12
g_l1:       .fill 512, 8, 0
g_l0:       .fill 512, 8, 0
s_l2:       .fill 512, 8, 0
s_l1:       .fill 512, 8, 0
s_l0:       .fill 512, 8, 0
vs_l2:      .fill 512, 8, 0
vs_l1:      .fill 512, 8, 0
vs_l0:      .fill 512, 8, 0
hs_page:
  .rept 512
  .dword 0xaaaaaaaaaaaaaaaa
  .endr
guest_page:
  .rept 512
  .dword 0xbbbbbbbbbbbbbbbb
  .endr
decoy_page:
  .rept 512
  .dword 0xcccccccccccccccc
  .endr
