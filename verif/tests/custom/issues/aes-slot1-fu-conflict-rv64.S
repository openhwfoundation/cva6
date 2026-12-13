# SPDX-License-Identifier: Apache-2.0
# SUCCESS(a0=0) iff an AES instruction that can issue in slot 1 does not disturb the
# older slot-0 instruction (variants 1 to 6), and a slot-0 AES instruction is not
# disturbed by a younger slot-1 branch (variants 7 and 8). Variants 1 to 6 are a
# slot-0 instruction followed by aes64es a1, x0, x0 (result 0x6363636363636363).
# A taken branch is followed by the AES instruction on the wrong path, so its
# result must not be written.
# a0 = n: variant n went wrong (or the core hangs).
  .section .text
  .option norvc
  .globl main
main:
  li a0, 0
  li t6, 0x6363636363636363
  li s0, 1
  li s1, 1
  li s2, 2
  li t0, 3

  # 1: taken beq, AES on the wrong path
  li a1, 0
  .p2align 3
  beq s0, s1, 1f
  .word 0x320005b3          # aes64es a1, x0, x0
1:
  bnez a1, bad1

  # 2: not-taken bne, AES on the correct path
  .p2align 3
  bne s0, s1, bad2
  .word 0x320005b3          # aes64es a1, x0, x0
  bne a1, t6, bad2

  # 3: taken jalr, AES on the wrong path
  li a1, 0
  la t1, 1f
  .p2align 3
  jalr x0, 0(t1)
  .word 0x320005b3          # aes64es a1, x0, x0
1:
  bnez a1, bad3

  # 4: add, AES
  li a1, 0
  .p2align 3
  add t2, t0, s2
  .word 0x320005b3          # aes64es a1, x0, x0
  bne a1, t6, bad4
  li t3, 5
  bne t2, t3, bad4

  # 5: AES, AES
  li a1, 0
  li a2, 0
  .p2align 3
  .word 0x320005b3          # aes64es a1, x0, x0
  .word 0x32000633          # aes64es a2, x0, x0
  bne a1, t6, bad5
  bne a2, t6, bad5

  # 6: mul, AES
  li a1, 0
  .p2align 3
  mul t2, t0, s2
  .word 0x320005b3          # aes64es a1, x0, x0
  bne a1, t6, bad6
  li t3, 6
  bne t2, t3, bad6

  # 7: AES, not-taken bne with non-zero operands
  li a1, 0
  .p2align 3
  .word 0x320005b3          # aes64es a1, x0, x0
  bne s0, s1, bad7
  bne a1, t6, bad7

  # 8: AES, taken beq
  li a1, 0
  .p2align 3
  .word 0x320005b3          # aes64es a1, x0, x0
  beq s0, s1, 1f
  j bad8
1:
  bne a1, t6, bad8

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
  j fin
bad5:
  li a0, 5
  j fin
bad6:
  li a0, 6
  j fin
bad7:
  li a0, 7
  j fin
bad8:
  li a0, 8
fin:
  jal exit
