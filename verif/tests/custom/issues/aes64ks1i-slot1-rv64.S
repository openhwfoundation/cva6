# SPDX-License-Identifier: Apache-2.0
# SUCCESS(a0=0) iff aes64ks1i takes its round number from its own encoding wherever
# it sits in the fetch group. rs1 = 0 and rnum = 5, so the result is
# {0x63636363 ^ 0x20, 0x63636363 ^ 0x20}. After 0..3 preceding addi instructions
# (round number 0 in their immediate), the instruction issues in either slot.
# a0 = n (1..4): variant n returned a wrong value.
  .section .text
  .option norvc
  .globl main
main:
  li a0, 0
  li t6, 0x6363634363636343
  .p2align 3
  .word 0x31551593          # aes64ks1i a1, a0, 5
  bne a1, t6, bad1
  .p2align 3
  addi t0, t0, 0
  .word 0x31551593          # aes64ks1i a1, a0, 5
  bne a1, t6, bad2
  .p2align 3
  addi t0, t0, 0
  addi t1, t1, 0
  .word 0x31551593          # aes64ks1i a1, a0, 5
  bne a1, t6, bad3
  .p2align 3
  addi t0, t0, 0
  addi t1, t1, 0
  addi t2, t2, 0
  .word 0x31551593          # aes64ks1i a1, a0, 5
  bne a1, t6, bad4
  li a0, 0
  j fin
bad1:
  li a0, 1
  j fin
bad2:
  li a0, 2
  j fin
bad3:
  li a0, 3
  j fin
bad4:
  li a0, 4
fin:
  jal exit
