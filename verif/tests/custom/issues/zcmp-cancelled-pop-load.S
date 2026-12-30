# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# Zcmp instructions on the wrong path of a mispredicted branch must not
# change the results of younger instructions.
#
# Each round runs a taken branch over a Zcmp instruction. The branch is
# cold, so it is predicted not taken, and it waits for its operand: on
# superscalar targets the first micro-op of the Zcmp instruction issues
# with it and is cancelled. For cm.pop, this micro-op is a load, which
# can return after its scoreboard entry was given to an instruction of
# the correct path. The divu keeps the li instructions behind it in the
# scoreboard, so a late write to any of their entries shows in a register.
#
# The rounds delay the load in different ways: with a cache miss, with 1
# to 3 stores to the loaded address that wait for the div to commit, and
# with a DTLB miss on the targets with Sv39. Every round uses its own
# branch and its own frame. The cm.mva01s round checks that a cancelled
# first move leaves the scoreboard: otherwise the core hangs.
#
# On failure, TESTNUM is the number of the round.

#include "riscv_test.h"

#if __riscv_xlen == 64
#define SREG sd
#define STALE 0x5a5a5a5a5a5a5a5a
#define QUOTIENT 0x5555555555555555
RVTEST_RV64M
#else
#define SREG sw
#define STALE 0x5a5a5a5a
#define QUOTIENT 0x55555555
RVTEST_RV32M
#endif

#define MISA_S (1 << 18)
#define SATP_SV39 0x8000000000000000
#define MPRV_MPP_S (MSTATUS_MPRV | (MSTATUS_MPP & (MSTATUS_MPP >> 1)))
#define PTE_NEXT_LEVEL PTE_V
#define PTE_LEAF_RW (PTE_V | PTE_R | PTE_W | PTE_A | PTE_D)

  # \table[\vpn(\va)] = PTE of \target. Clobbers t0 to t2.
  .macro SET_PTE table, shift, va, target, flags
  la      t0, \target
  srli    t0, t0, 12
  slli    t0, t0, 10
  ori     t0, t0, \flags
  la      t1, \va
  srli    t1, t1, \shift
  andi    t1, t1, 0x1ff
  slli    t1, t1, 3
  la      t2, \table
  add     t2, t2, t1
  SREG    t0, 0(t2)
  .endm

  # \stores: number of stores to the address of the first load of the pop
  .macro ROUND num, stores, insn, operands:vararg
  li      TESTNUM, \num
  la      sp, frames + 64 * \num
  li      a0, 7
  li      a1, 1
  li      a2, -1
  li      a3, 3
  li      a4, STALE
  .p2align 4
  div     t0, a0, a1
  .rept \stores
  SREG    a4, (16 - __riscv_xlen / 8)(sp)
  .endr
  bnez    t0, 1f
  \insn \operands
1:
  divu    a5, a2, a3
  li      s2, 1
  li      s3, 2
  li      s4, 3
  li      s5, 4
  li      s6, 5
  li      s7, 6
  li      s8, 7
  li      s9, 8
  li      s10, 9
  li      t0, QUOTIENT
  bne     a5, t0, fail
  li      t0, 1
  bne     s2, t0, fail
  li      t0, 2
  bne     s3, t0, fail
  li      t0, 3
  bne     s4, t0, fail
  li      t0, 4
  bne     s5, t0, fail
  li      t0, 5
  bne     s6, t0, fail
  li      t0, 6
  bne     s7, t0, fail
  li      t0, 7
  bne     s8, t0, fail
  li      t0, 8
  bne     s9, t0, fail
  li      t0, 9
  bne     s10, t0, fail
  .endm

RVTEST_CODE_BEGIN

  ROUND 1, 0, cm.pop, {ra}, 16
  ROUND 2, 1, cm.pop, {ra}, 16
  ROUND 3, 2, cm.pop, {ra}, 16
  ROUND 4, 3, cm.pop, {ra}, 16
  ROUND 5, 0, cm.mva01s, s0, s1

#if __riscv_xlen == 64
  # The load of the last round goes through Sv39 with an empty DTLB.
  csrr    t0, misa
  li      t1, MISA_S
  and     t0, t0, t1
  beqz    t0, pass
  SET_PTE root, 30, frames, l1, PTE_NEXT_LEVEL
  SET_PTE l1, 21, frames, l0, PTE_NEXT_LEVEL
  SET_PTE l0, 12, frames, frames, PTE_LEAF_RW
  la      t0, root
  srli    t0, t0, 12
  li      t1, SATP_SV39
  or      t0, t0, t1
  csrw    satp, t0
  csrr    t1, satp
  bne     t0, t1, pass
  li      s11, MPRV_MPP_S

  # The divisions outlast the TLB flush, which visits the shared TLB sets one
  # by one on targets with H and holds page walks meanwhile.
  .macro ROUND_SV39 num, insn, operands:vararg
  sfence.vma
  li      t0, -1
  li      t1, 3
  divu    t2, t0, t1
  divu    t2, t0, t1
  csrs    mstatus, s11
  ROUND \num, 0, \insn, \operands
  csrc    mstatus, s11
  .endm

  ROUND_SV39 6, cm.pop, {ra}, 16
#endif

pass:
  RVTEST_PASS

fail:
  li      t0, MSTATUS_MPRV
  csrc    mstatus, t0
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  .align 12
root:
  .fill 4096, 1, 0
l1:
  .fill 4096, 1, 0
l0:
  .fill 4096, 1, 0
frames:
  .fill 4096, 1, 0x5a
RVTEST_DATA_END
