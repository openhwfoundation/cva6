# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Regression test: a fetch outside the execute regions raises an
# instruction access fault (mcause 1), also without PMP entries.
#
# The fetch faults in M-mode with translation off, then in S-mode and in
# U-mode through an Sv39 gigapage that maps a physical address outside
# the execute regions. Each trap must report mcause 1, mepc the fetch
# address, mtval zero or the fetch address, and the privilege of the
# fetch in mstatus.MPP. After the M-mode fetch, a fetch from an unmapped
# page checks that translation is on; without an MMU the test ends there.
#
# Exit code: 0 on success, else the number of the failing check.

  .section .text
  .align 2

  .equ MSTATUS_MPP_MASK,   0x1800
  .equ MSTATUS_MPP_S,      0x0800
  .equ SATP_MODE_SV39,     8 << 60
  .equ INSTR_ACCESS_FAULT, 1
  .equ INSTR_PAGE_FAULT,   12
  .equ ECALL_FROM_S,       9
  # Physical address outside the execute regions, with nothing mapped
  .equ NO_EXEC_PA,         0x40000000
  # Fetch address of the M-mode case
  .equ NO_EXEC_M,          0x052f5f40
  # Gigapages mapping NO_EXEC_PA: VPN[2] = 1 without U, VPN[2] = 4 with U
  .equ NO_EXEC_VA_S,       0x40000000
  .equ NO_EXEC_VA_U,       0x100000000
  # V R X A, then the same with U
  .equ LEAF_RX,            0x4b
  .equ LEAF_RXU,           0x5b

  .globl main

  # Checks a trap recorded by m_trap: mcause in s2, mepc in s3, mtval in
  # s4, mstatus.MPP in s5. Uses the checks \n to \n + 3.
.macro CHECK_TRAP n, cause, addr, mpp
  li      a0, \n
  li      t1, \cause
  bne     s2, t1, finish
  li      a0, \n + 1
  li      t1, \addr
  bne     s3, t1, finish
  li      a0, \n + 2
  beqz    s4, 1f
  bne     s4, t1, finish
1:
  li      a0, \n + 3
  li      t1, \mpp
  bne     s5, t1, finish
.endm

main:
  la      t0, m_trap
  csrw    mtvec, t0
  csrw    medeleg, zero
  csrw    mideleg, zero
  csrw    mie, zero

  # Allow S-mode and U-mode accesses everywhere when PMP entries exist.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0

  # Sv39 root table: the two gigapages of NO_EXEC_PA, nothing else.
  la      t1, root
  li      t0, ((NO_EXEC_PA >> 12) << 10) | LEAF_RX
  sd      t0, (8 * 1)(t1)
  li      t0, ((NO_EXEC_PA >> 12) << 10) | LEAF_RXU
  sd      t0, (8 * 4)(t1)
  srli    t0, t1, 12
  li      t2, SATP_MODE_SV39
  or      t0, t0, t2
  csrw    satp, t0
  sfence.vma

  # M-mode, translation off.
  la      t6, 1f
  li      t0, NO_EXEC_M
  jr      t0
1:
  CHECK_TRAP 1, INSTR_ACCESS_FAULT, NO_EXEC_M, MSTATUS_MPP_MASK

  # S-mode fetch of a page the table does not map: a page fault with an
  # MMU. Without one, s_no_mmu runs and its ecall ends the test.
  la      a1, s_no_mmu
  li      a2, MSTATUS_MPP_S
  jal     ra, enter
  li      t1, ECALL_FROM_S
  beq     s2, t1, pass
  li      a0, 5
  li      t1, INSTR_PAGE_FAULT
  bne     s2, t1, finish

  # S-mode, through the gigapage without U.
  li      a1, NO_EXEC_VA_S
  li      a2, MSTATUS_MPP_S
  jal     ra, enter
  CHECK_TRAP 6, INSTR_ACCESS_FAULT, NO_EXEC_VA_S, MSTATUS_MPP_S

  # U-mode, through the gigapage with U.
  li      a1, NO_EXEC_VA_U
  li      a2, 0
  jal     ra, enter
  CHECK_TRAP 10, INSTR_ACCESS_FAULT, NO_EXEC_VA_U, 0

pass:
  li      a0, 0

finish:
  jal     exit

  # Enters the privilege mode in a2 (as an MPP value) at a1. The trap
  # returns to ra in M-mode.
enter:
  mv      t6, ra
  csrw    mepc, a1
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  csrs    mstatus, a2
  mret

  # Reached in S-mode without an MMU only.
s_no_mmu:
  ecall

  # Records mcause, mepc, mtval and mstatus.MPP, then continues in M-mode
  # at t6.
  .align 2
m_trap:
  csrr    s2, mcause
  csrr    s3, mepc
  csrr    s4, mtval
  csrr    s5, mstatus
  li      t0, MSTATUS_MPP_MASK
  and     s5, s5, t0
  jr      t6

  .section .data
  .align 12
root:
  .fill 512, 8, 0
