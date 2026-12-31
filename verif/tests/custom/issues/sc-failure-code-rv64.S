# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# A failed SC writes the failure code 1 to rd and does not store; a
# successful SC writes 0 and stores. Checks 1 to 3 run an SC.D, an SC.W
# on the low word and an SC.W on the high word of a doubleword without a
# reservation. Checks 4 and 5 run an LR.D/SC.D pair and an LR.W/SC.W
# pair on the high word. Exit code 0 when every check passes, else the
# number of the first check that fails.

  .section .text
  .align 2

  .equ VALUE,  0x0123456789abcdef
  .equ STORED, 0x1122334455667788

  .globl main

main:
  la      t1, data
  addi    t2, t1, 4
  li      t3, 1
  li      t4, VALUE
  li      t5, STORED

  # 1: SC.D without a reservation.
  li      a0, 1
  li      a1, -1
  sc.d    a1, t5, (t1)
  bne     a1, t3, finish
  ld      a2, 0(t1)
  bne     a2, t4, finish

  # 2: SC.W on the low word without a reservation.
  li      a0, 2
  li      a1, -1
  sc.w    a1, t5, (t1)
  bne     a1, t3, finish
  ld      a2, 0(t1)
  bne     a2, t4, finish

  # 3: SC.W on the high word without a reservation.
  li      a0, 3
  li      a1, -1
  sc.w    a1, t5, (t2)
  bne     a1, t3, finish
  ld      a2, 0(t1)
  bne     a2, t4, finish

  # 4: LR.D then SC.D to the same doubleword.
  li      a0, 4
  li      a1, -1
  lr.d    a2, (t1)
  bne     a2, t4, finish
  sc.d    a1, t5, (t1)
  bnez    a1, finish
  ld      a2, 0(t1)
  bne     a2, t5, finish

  # 5: LR.W then SC.W on the high word.
  li      a0, 5
  li      a1, -1
  lr.w    a2, (t2)
  srai    a4, t5, 32
  bne     a2, a4, finish
  sc.w    a1, t4, (t2)
  bnez    a1, finish
  ld      a2, 0(t1)
  slli    a3, t4, 32
  slli    a4, t5, 32
  srli    a4, a4, 32
  or      a3, a3, a4
  bne     a2, a3, finish

  li      a0, 0
finish:
  jal     exit

  .section .data
  .align 3
data:
  .dword VALUE
