# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test for CVA6 issue #3847.
#
# The G stage checks every access as a U-mode access, the implicit reads
# of VS-stage page tables included. A load, a store and a fetch whose
# VS-stage walk reads a table through a G-stage leaf without U must
# raise a guest-page fault: mtval2 is the guest physical address of the
# VS-stage PTE shifted right by 2, mtinst is 0x3000, mtval is the
# virtual address or zero (targets without TvalEn). Each access first
# completes with U set on that leaf. The test clears U on the leaf of
# the root table, then on the leaf of the last table.

  .option arch, +h
  .section .text
  .align 2

  .equ CSR_HSTATUS,      0x600
  .equ CSR_HEDELEG,      0x602
  .equ CSR_HGATP,        0x680
  .equ CSR_VSATP,        0x280
  .equ CSR_MTVAL2,       0x34b
  .equ CSR_MTINST,       0x34a
  .equ HSTATUS_SPVP,     0x100
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ ECALL_VS,         10
  .equ INSTR_GUEST_PAGE_FAULT, 20
  .equ LOAD_GUEST_PAGE_FAULT,  21
  .equ STORE_GUEST_PAGE_FAULT, 23
  .equ TINST_READ_64,    0x3000
  .equ PTE_U,            0x10
  .equ PTE_NEXT,         0x01
  # V R W X A D
  .equ LEAF_RWX,         0xcf
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  # VS-stage virtual addresses: data and code pages.
  .equ VA_D,             0x200000
  .equ VA_F,             0x201000
  .equ VALUE,            0x0123456789abcdef
  .equ STORED,           0x1122334455667788

  # \tbl[index of \addr at \shift] = PTE to the address in \tgt with
  # \flags (t0, t1 clobbered)
  .macro set_pte tbl, addr, shift, tgt, flags
  la      t1, \tbl
  srli    t0, \addr, \shift
  andi    t0, t0, 0x1ff
  slli    t0, t0, 3
  add     t1, t1, t0
  srli    t0, \tgt, 12
  slli    t0, t0, 10
  ori     t0, t0, \flags
  sd      t0, 0(t1)
  .endm

  .globl main

main:
  li      t6, 0
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  la      t0, m_trap
  csrw    mtvec, t0

  # Allow the guest accesses to the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # G stage (Sv39x4), identity: the gigapage at 0x80000000 through g_l1
  # with megapages, except the megapage of the VS-stage tables, mapped
  # through g_l0 with 4 KiB leaves. All leaves have U.
  li      a2, 0x80000000
  li      a3, 0x200000
  li      a4, 512
  la      a5, g_l1
1:
  srli    t0, a2, 12
  slli    t0, t0, 10
  ori     t0, t0, LEAF_RWXU
  sd      t0, 0(a5)
  add     a2, a2, a3
  addi    a5, a5, 8
  addi    a4, a4, -1
  bnez    a4, 1b
  la      a2, vs_l2
  li      t0, -0x200000
  and     a2, a2, t0
  li      a3, 0x1000
  li      a4, 512
  la      a5, g_l0
1:
  srli    t0, a2, 12
  slli    t0, t0, 10
  ori     t0, t0, LEAF_RWXU
  sd      t0, 0(a5)
  add     a2, a2, a3
  addi    a5, a5, 8
  addi    a4, a4, -1
  bnez    a4, 1b
  la      a2, vs_l2
  la      a3, g_l0
  set_pte g_l1, a2, 21, a3, PTE_NEXT
  la      a3, g_l1
  set_pte g_root, a2, 30, a3, PTE_NEXT
  la      t0, g_root
  srli    t0, t0, 12
  li      t1, 8 << 60
  or      t0, t0, t1
  csrw    CSR_HGATP, t0

  # VS stage (Sv39): VA_D -> data, VA_F -> code_page, without U;
  # the gigapage at 0x80000000 identity for the code run in VS-mode.
  li      a2, VA_D
  la      a3, vs_l1
  set_pte vs_l2, a2, 30, a3, PTE_NEXT
  la      a3, vs_l0
  set_pte vs_l1, a2, 21, a3, PTE_NEXT
  la      a3, data
  set_pte vs_l0, a2, 12, a3, LEAF_RWX
  li      a2, VA_F
  la      a3, code_page
  set_pte vs_l0, a2, 12, a3, LEAF_RWX
  la      t1, vs_l2
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 2)(t1)
  la      t0, vs_l2
  srli    t0, t0, 12
  li      t1, 8 << 60
  or      t0, t0, t1
  csrw    CSR_VSATP, t0
  li      t0, HSTATUS_SPVP
  csrs    CSR_HSTATUS, t0
  hfence.gvma
  hfence.vvma

  li      s6, VA_D
  li      s7, VA_F
  li      s10, STORED
  li      s11, VALUE

  # Control: U set on every G-stage leaf.
  li      s2, -1
  li      a2, 0
  hlv.d   a2, (s6)
  li      a0, 1
  bgez    s2, finish
  li      a0, 2
  bne     a2, s11, finish
  hsv.d   s10, (s6)
  li      a0, 3
  bgez    s2, finish
  la      t0, data
  ld      t1, 0(t0)
  li      a0, 4
  bne     t1, s10, finish
  sd      s11, 0(t0)
  la      t6, 2f
  jal     ra, run_vs
2:
  li      a0, 5
  li      t1, ECALL_VS
  bne     s2, t1, finish

  # U cleared on the G-stage leaf of the VS root table (level 2).
  la      a5, vs_l2
  li      s8, 10
  srli    s9, a5, 2
  mv      a4, s9
  jal     ra, faults

  # U cleared on the G-stage leaf of the last VS table (level 0).
  la      a5, vs_l0
  li      s8, 30
  srli    s9, a5, 2
  addi    a4, s9, 2
  jal     ra, faults

pass:
  li      a0, 0

finish:
  jal     exit

  # Clears U on the G-stage leaf of the table at a5, checks a load, a
  # store and a fetch, then sets U again. s9 and a4 are the expected
  # mtval2 of the data and code walks, s8 the base of the a0 codes.
faults:
  mv      s0, ra
  la      t1, g_l0
  srli    t0, a5, 12
  andi    t0, t0, 0x1ff
  slli    t0, t0, 3
  add     s1, t1, t0
  ld      t0, 0(s1)
  andi    t0, t0, ~PTE_U
  sd      t0, 0(s1)
  hfence.gvma
  hfence.vvma

  li      s2, -1
  hlv.d   a2, (s6)
  addi    a0, s8, 1
  li      t1, LOAD_GUEST_PAGE_FAULT
  bne     s2, t1, finish
  addi    a0, s8, 2
  beqz    s3, 3f
  bne     s3, s6, finish
3:
  addi    a0, s8, 3
  bne     s4, s9, finish
  addi    a0, s8, 4
  li      t1, TINST_READ_64
  bne     s5, t1, finish

  li      s2, -1
  hsv.d   s10, (s6)
  addi    a0, s8, 5
  li      t1, STORE_GUEST_PAGE_FAULT
  bne     s2, t1, finish
  addi    a0, s8, 6
  beqz    s3, 3f
  bne     s3, s6, finish
3:
  addi    a0, s8, 7
  bne     s4, s9, finish
  addi    a0, s8, 8
  li      t1, TINST_READ_64
  bne     s5, t1, finish
  la      t0, data
  ld      t1, 0(t0)
  addi    a0, s8, 9
  bne     t1, s11, finish

  la      t6, 2f
  jal     ra, run_vs
2:
  addi    a0, s8, 10
  li      t1, INSTR_GUEST_PAGE_FAULT
  bne     s2, t1, finish
  addi    a0, s8, 11
  beqz    s3, 3f
  bne     s3, s7, finish
3:
  addi    a0, s8, 12
  bne     s4, a4, finish
  addi    a0, s8, 13
  li      t1, TINST_READ_64
  bne     s5, t1, finish

  ld      t0, 0(s1)
  ori     t0, t0, PTE_U
  sd      t0, 0(s1)
  hfence.gvma
  hfence.vvma
  mv      ra, s0
  ret

  # Runs code_page in VS-mode at VA_F. The trap handler returns to t6.
run_vs:
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrs    mstatus, t0
  csrw    mepc, s7
  li      s2, -1
  mret

  # Records mcause, mtval, mtval2 and mtinst in s2 to s5. Continues in
  # M-mode at t6 when t6 is not zero, else after the trapping
  # instruction.
  .align 2
m_trap:
  csrr    s2, mcause
  csrr    s3, mtval
  csrr    s4, CSR_MTVAL2
  csrr    s5, CSR_MTINST
  beqz    t6, 1f
  csrw    mepc, t6
  li      t5, MSTATUS_MPP_MASK
  csrs    mstatus, t5
  li      t5, MSTATUS_MPV
  csrc    mstatus, t5
  li      t6, 0
  mret
1:
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret

  .align 12
code_page:
  ecall

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
g_l1:
  .fill 512, 8, 0
g_l0:
  .fill 512, 8, 0
vs_l2:
  .fill 512, 8, 0
vs_l1:
  .fill 512, 8, 0
vs_l0:
  .fill 512, 8, 0
data:
  .dword VALUE
