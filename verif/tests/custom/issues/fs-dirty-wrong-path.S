# See LICENSE for license details.

#*****************************************************************************
# fs-dirty-wrong-path.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3362.
#
# The spec allows FS to become Dirty through errant speculation, but notes
# that a platform may disallow it to close a side channel. CVA6 does not set
# FS to Dirty for an FPU instruction on the wrong path of a mispredicted
# branch, which never retires.
#
# Each round sets FS to Initial, then runs a taken branch over an fadd.s.
# The branch is cold, so it is predicted not taken and the fadd.s is on the
# wrong path. With SpeculativeSb the fadd.s enters the scoreboard and is
# dropped at commit. The test then checks that FS is still Initial. The
# rounds place the branch at different offsets in the fetch block.

#define MSTATUS_FS         0x6000
#define MSTATUS_FS_INITIAL 0x2000

  .text
  .option norvc
  .globl main
main:
  li      s0, MSTATUS_FS
  li      s1, MSTATUS_FS_INITIAL
  li      s4, 1

  .macro ROUND pad
  csrc    mstatus, s0
  csrs    mstatus, s1
  .p2align 3
  .rept \pad
  nop
  .endr
  bnez    s4, 1f
  fadd.s  f1, f2, f3
  fadd.s  f4, f5, f6
1:
  csrr    t0, mstatus
  and     t0, t0, s0
  bne     t0, s1, fail
  .endm

  ROUND 0
  ROUND 1
  ROUND 2
  ROUND 3
  ROUND 0
  ROUND 1
  ROUND 2
  ROUND 3

  li      a0, 0
  jal  exit

fail:
  li      a0, 1
  jal  exit
