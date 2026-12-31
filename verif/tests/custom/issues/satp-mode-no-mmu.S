# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Without an MMU, satp only supports MODE = Bare. Writes of other MODEs
# have no effect. mstatus.SUM is then read-only zero.
#
# The test writes satp with the paging mode of the XLEN (Sv39 or Sv32)
# and the address of a root page table of zeros, then decides by what it
# reads back:
#   - the write traps: no S-mode, nothing else to check;
#   - MODE reads the paging mode: a load with MPRV = 1 and MPP = S must
#     raise a load page fault, as the root table holds no valid PTE;
#   - MODE reads Bare: satp must still read zero. SUM must also read
#     zero after writes through mstatus and through sstatus.
#
# Exit codes: 0 pass, 1 satp reads neither Bare nor the value written,
# 2 no page fault with MODE set, 3 other trap than a load page fault,
# 4 satp changed by the write of an unsupported MODE, 5 SUM set after
# the mstatus write, 6 SUM set after the sstatus write, 7 unexpected
# trap.

  .section .text
  .align 2

#if __riscv_xlen == 64
  .equ SATP_MODE_SHIFT,  60
  .equ SATP_MODE_SV,     8
#else
  .equ SATP_MODE_SHIFT,  31
  .equ SATP_MODE_SV,     1
#endif
  .equ MSTATUS_MPP_MASK, 0x00001800
  .equ MSTATUS_MPP_S,    0x00000800
  .equ MSTATUS_MPRV,     0x00020000
  .equ MSTATUS_SUM,      0x00040000
  .equ CAUSE_ILLEGAL,    2
  .equ CAUSE_LOAD_PF,    13

  .globl main

main:
  # s0 tells the trap handler where the trap comes from: 1 satp writes,
  # 2 load with MPRV, 0 elsewhere.
  li      s0, 1
  la      t0, trap_handler
  csrw    mtvec, t0

  # s1 = paging mode and root table, written to satp after zero.
  la      t0, root_table
  srli    t0, t0, 12
  li      t1, SATP_MODE_SV
  slli    t1, t1, SATP_MODE_SHIFT
  or      s1, t0, t1
  csrw    satp, zero
  csrw    satp, s1
  li      s0, 0
  csrr    s2, satp
  srli    t0, s2, SATP_MODE_SHIFT
  beqz    t0, bare_only
  bne     s2, s1, fail_satp

  # MODE is set: loads with MPRV = 1 and MPP = S are translated.
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x0f
  csrw    pmpcfg0, t0
  sfence.vma
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      s0, 2
  li      t0, MSTATUS_MPP_S | MSTATUS_MPRV
  csrs    mstatus, t0
  la      t1, root_table
  lw      t2, 0(t1)
  li      t0, MSTATUS_MPRV
  csrc    mstatus, t0
  li      a0, 2
  j       finish

bare_only:
  bnez    s2, fail_satp_changed
  li      t0, MSTATUS_SUM
  csrs    mstatus, t0
  csrr    t1, mstatus
  csrc    mstatus, t0
  and     t1, t1, t0
  bnez    t1, fail_mstatus
  li      t0, MSTATUS_SUM
  csrs    sstatus, t0
  csrr    t1, sstatus
  csrr    t2, mstatus
  csrc    sstatus, t0
  or      t1, t1, t2
  and     t1, t1, t0
  bnez    t1, fail_sstatus
  j       pass

  .align 2
trap_handler:
  csrr    t0, mcause
  li      t1, 1
  beq     s0, t1, satp_trap
  li      t1, 2
  beq     s0, t1, load_trap
  j       fail_trap

satp_trap:
  # No S-mode: satp does not exist.
  li      t1, CAUSE_ILLEGAL
  bne     t0, t1, fail_trap
  j       pass

load_trap:
  li      t1, MSTATUS_MPRV
  csrc    mstatus, t1
  csrw    satp, zero
  sfence.vma
  li      t1, CAUSE_LOAD_PF
  bne     t0, t1, fail_cause

pass:
  li      a0, 0
  j       finish

fail_satp:
  li      a0, 1
  j       finish

fail_cause:
  li      a0, 3
  j       finish

fail_satp_changed:
  li      a0, 4
  j       finish

fail_mstatus:
  li      a0, 5
  j       finish

fail_sstatus:
  li      a0, 6
  j       finish

fail_trap:
  li      a0, 7

finish:
  jal     exit

  .section .data
  .align 12
root_table:
  .zero 4096
