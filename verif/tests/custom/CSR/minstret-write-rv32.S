# See LICENSE for license details.

#*****************************************************************************
# minstret-write-rv32.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3052.
#
# A CSR write to minstret or minstreth is done instead of the increment of
# instret by the same instruction (Unprivileged ISA, Zicsr chapter: "If a CSR
# access instruction writes such a CSR, the explicit write is done instead of
# the update from the side effect."). On RV32 the write of one half must
# therefore leave the other half unchanged:
#
#   1. minstret = 0xffffffff, then a second csrw minstret, 0xffffffff:
#      the increment carry must not reach minstreth.
#   2. minstret = 0xffffffff, then csrw minstreth: minstret must stay
#      0xffffffff (not wrap to 0).
#   3. minstret = 0x100, then csrw minstreth: minstret must stay 0x100.
#
# Each check reads the counter right after the write, so the read sees the
# written value (no instruction retires in between).

    .text
    .globl main
main:
    li   s0, -1
    li   s1, 5

    # 1. carry of the increment into minstreth
    csrw minstreth, s1
    csrw minstret, s0
    csrw minstret, s0
    csrr t0, minstreth
    bne  t0, s1, fail_1

    # 2. low half wraps when minstreth is written
    li   s1, 9
    csrw minstret, s0
    csrw minstreth, s1
    csrr t0, minstret
    bne  t0, s0, fail_2

    # 3. low half increments when minstreth is written
    li   s2, 0x100
    csrw minstret, s2
    csrw minstreth, s1
    csrr t0, minstret
    bne  t0, s2, fail_3

    li   a0, 0
    jal  exit

fail_1:
    li   a0, 1
    jal  exit
fail_2:
    li   a0, 2
    jal  exit
fail_3:
    li   a0, 3
    jal  exit
