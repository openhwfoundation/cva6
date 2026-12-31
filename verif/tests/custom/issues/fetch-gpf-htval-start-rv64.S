# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# On an instruction guest-page fault, mtval2 and htval hold the guest
# physical address of the fetch, shifted right by 2. With a fetch block
# of 8 bytes (SuperscalarEn), an instruction at a GPA that is 4 mod 8 is
# fetched from the block at GPA & ~7, and that address must not be the
# one reported. Each check jumps from VS-mode or VU-mode to an address
# that is 4 mod 8 (or 0 mod 8, the control) and checks the cause, then
# mtval2 (trap taken in M-mode) or htval (trap delegated to HS-mode).
# The fault of an implicit access of the VS-stage walk reports the GPA
# of the PTE, whatever the low bits of the fetch address.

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
  .equ MSTATUS_MPP_MASK, 0x1800
  .equ MSTATUS_MPP_S,    0x800
  .equ MSTATUS_MPV,      0x8000000000
  .equ INSTR_GUEST_PAGE_FAULT, 20
  .equ ECALL_FROM_S,     9
  .equ READ_64_PSEUDO,   0x3000
  # V R W X A D
  .equ LEAF_RWX,         0xcf
  # V R W X U A D
  .equ LEAF_RWXU,        0xdf
  # V R W U A D
  .equ LEAF_RWU,         0xd7
  # Guest code page offset of the fetches below
  .equ OFF4,             0x1004
  .equ OFF0,             0x1000
  # GPA of the level-1 table of VA 0x180000000, not mapped at the G stage
  .equ PT_GPA,           0xc0200000

  .globl main

main:
  csrw    medeleg, zero
  csrw    CSR_HEDELEG, zero
  la      t0, m_trap
  csrw    mtvec, t0
  la      t0, s_trap
  csrw    stvec, t0

  # Allow the guest accesses to the test image.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # G stage (Sv39x4), gigapages:
  # GPA 0x80000000 -> 0x80000000, readable, writable and executable;
  # GPA 0xc0000000 is not mapped;
  # GPA 0x100000000 -> 0x80000000, readable and writable, not executable.
  la      t1, g_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 2)(t1)
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWU
  sd      t0, (8 * 4)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_HGATP, t0

  # VS stage (Sv39), gigapages:
  # VA 0x80000000 -> GPA 0x80000000, without U (VS-mode code);
  # VA 0xc0000000 -> GPA 0x80000000, with U (VU-mode code);
  # VA 0x100000000 -> GPA 0xc0000000, without U;
  # VA 0x140000000 -> GPA 0xc0000000, with U;
  # VA 0x180000000 -> level-1 table at GPA PT_GPA;
  # VA 0x1c0000000 -> GPA 0x100000000, without U.
  la      t1, vs_root
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 2)(t1)
  li      t0, ((0x80000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 3)(t1)
  li      t0, ((0xc0000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 4)(t1)
  li      t0, ((0xc0000000 >> 12) << 10) | LEAF_RWXU
  sd      t0, (8 * 5)(t1)
  li      t0, ((PT_GPA >> 12) << 10) | 1
  sd      t0, (8 * 6)(t1)
  li      t0, ((0x100000000 >> 12) << 10) | LEAF_RWX
  sd      t0, (8 * 7)(t1)
  srli    t0, t1, 12
  li      t2, 8 << 60
  or      t0, t0, t2
  csrw    CSR_VSATP, t0
  hfence.gvma
  hfence.vvma

  # 1-2: VS-mode fetch at GPA 0xc0001004, taken in M-mode.
  li      s2, 0x100000000 + OFF4
  li      s3, MSTATUS_MPP_S
  la      s4, g_jump
  jal     t6, guest
  li      a0, 1
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 2
  li      t0, (0xc0000000 + OFF4) >> 2
  bne     t4, t0, finish

  # 3-4: the same at GPA 0xc0001000 (0 mod 8).
  li      s2, 0x100000000 + OFF0
  jal     t6, guest
  li      a0, 3
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 4
  li      t0, (0xc0000000 + OFF0) >> 2
  bne     t4, t0, finish

  # 5-6: VU-mode fetch at GPA 0xc0001004, taken in M-mode.
  li      s2, 0x140000000 + OFF4
  li      s3, 0
  la      s4, g_jump
  li      t0, 0x40000000
  add     s4, s4, t0
  jal     t6, guest
  li      a0, 5
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 6
  li      t0, (0xc0000000 + OFF4) >> 2
  bne     t4, t0, finish

  # 7-10: the same two fetches delegated to HS-mode (htval).
  li      t0, 1 << INSTR_GUEST_PAGE_FAULT
  csrs    medeleg, t0
  li      s2, 0x100000000 + OFF4
  li      s3, MSTATUS_MPP_S
  la      s4, g_jump
  jal     t6, guest
  li      a0, 7
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 8
  li      t0, (0xc0000000 + OFF4) >> 2
  bne     t4, t0, finish
  li      s2, 0x140000000 + OFF4
  li      s3, 0
  li      t0, 0x40000000
  add     s4, s4, t0
  jal     t6, guest
  li      a0, 9
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 10
  li      t0, (0xc0000000 + OFF4) >> 2
  bne     t4, t0, finish
  csrw    medeleg, zero

  # 11-13: VS-mode fetch at 0x180001004, whose VS-stage walk reads a PTE
  # at a GPA without G-stage mapping: mtval2 is the GPA of that PTE and
  # mtinst the pseudoinstruction of the read.
  li      s2, 0x180000000 + OFF4
  li      s3, MSTATUS_MPP_S
  la      s4, g_jump
  jal     t6, guest
  li      a0, 11
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 12
  li      t0, PT_GPA >> 2
  bne     t4, t0, finish
  li      a0, 13
  li      t0, READ_64_PSEUDO
  bne     a3, t0, finish

  # 14-15: VS-mode load from a page whose G-stage leaf has no X, then a
  # jump into it at a GPA that is 4 mod 8: the fetch may find the
  # translation of the load in the TLB.
  la      t0, nx_target
  li      t1, 0x80000000
  sub     t0, t0, t1
  li      t1, 0x1c0000000
  add     s2, t0, t1
  li      t1, 0x100000000
  add     s5, t0, t1
  srli    s5, s5, 2
  la      s4, g_load_jump
  jal     t6, guest
  li      a0, 14
  li      t0, INSTR_GUEST_PAGE_FAULT
  bne     t3, t0, finish
  li      a0, 15
  bne     t4, s5, finish

pass:
  li      a0, 0

finish:
  jal     exit

  # Enters VS-mode (s3 = MPP_S) or VU-mode (s3 = 0) at s4 with MPV = 1.
  # The trap handlers continue in M-mode at t6.
guest:
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  csrs    mstatus, s3
  li      t0, MSTATUS_MPV
  csrs    mstatus, t0
  csrw    mepc, s4
  li      t3, -1
  li      t4, -1
  li      a3, -1
  mret

  # Guest code, run through VA = PA (VS-mode) or VA = PA + 0x40000000
  # (VU-mode).
g_jump:
  jalr    zero, 0(s2)
g_load_jump:
  lbu     a2, 0(s2)
  jalr    zero, 0(s2)

  # Never executed: reached only through the non-executable mapping.
  .align 3
  .option push
  .option norvc
  nop
nx_target:
  nop
  .option pop

  # Records mcause in t3, mtval2 in t4 and mtinst in a3, or keeps what
  # s_trap recorded (ecall from HS-mode), then continues in M-mode at t6.
  .align 2
m_trap:
  csrr    t5, mcause
  li      t0, ECALL_FROM_S
  beq     t5, t0, 1f
  mv      t3, t5
  csrr    t4, CSR_MTVAL2
  csrr    a3, CSR_MTINST
1:
  csrw    mepc, t6
  li      t5, MSTATUS_MPP_MASK
  csrs    mstatus, t5
  li      t5, MSTATUS_MPV
  csrc    mstatus, t5
  mret

  # Records scause in t3, htval in t4 and htinst in a3, then returns to
  # M-mode.
  .align 2
s_trap:
  csrr    t3, scause
  csrr    t4, CSR_HTVAL
  csrr    a3, CSR_HTINST
  ecall

  .section .data
  .align 14
g_root:
  .fill 2048, 8, 0
  .align 12
vs_root:
  .fill 512, 8, 0
