# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# ECALL, EBREAK, SRET and WFI encodings with rs1 or rd nonzero are
# reserved. HS-mode raises an illegal instruction exception (2) for them,
# so VS-mode raises the same exception, which medeleg and hedeleg delegate
# to the guest. A virtual instruction exception (22) cannot be delegated
# to VS-mode.
#   1. ecall with rd = 8:          cause 2 in VS-mode
#   2. ebreak with rs1 = 5:        cause 2 in VS-mode
#   3. sret with rd = 3:           cause 2 in VS-mode
#   4. wfi with rs1 = 5:           cause 2 in VS-mode
#   5. sfence.vma t0, zero:        no trap
#   6. hfence.vvma t0, zero:       cause 22 in M-mode
#   7. ecall:                      cause 10 in M-mode, end of the test
# Both handlers return to the next instruction in VS-mode.
# The exit code is the number of the failing check, 10 for a wrong number
# of traps.

  .equ CAUSE_ILLEGAL_INSTRUCTION, 2
  .equ CAUSE_VIRTUAL_INSTRUCTION, 22
  .equ CAUSE_VS_ECALL,            10
  .equ IN_VS,                     0x100
  .equ CSR_VSTVEC,                0x205
  .equ MSTATUS_MPP,               0x0000000000001800
  .equ MSTATUS_MPP_S,             0x0000000000000800
  .equ MSTATUS_MPV,               0x0000008000000000

  .section  .text
  .option   norvc
  .globl    main

main:
  la    t0, m_handler
  csrw  mtvec, t0
  la    t0, vs_handler
  csrw  CSR_VSTVEC, t0
  li    t0, 1 << CAUSE_ILLEGAL_INSTRUCTION
  csrw  medeleg, t0
  csrw  hedeleg, t0

  li    t0, -1
  csrw  pmpaddr0, t0
  li    t0, 0x1f
  csrw  pmpcfg0, t0

  # Return to VS-mode: MPP = S, MPV = 1.
  li    t0, MSTATUS_MPP
  csrc  mstatus, t0
  li    t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs  mstatus, t0

  li    s1, 0                   # number of traps
  li    s2, 0                   # number of the failing check
  la    t0, test
  csrw  mepc, t0
  mret

test:
  .word 0x00000473              # 1. ecall with rd = 8
  .word 0x00128073              # 2. ebreak with rs1 = 5
  .word 0x102001f3              # 3. sret with rd = 3
  .word 0x10528073              # 4. wfi with rs1 = 5
  sfence.vma t0, zero           # 5. well formed
  hfence.vvma t0, zero          # 6. well formed
  ecall                         # 7. back to M-mode
1:
  j     1b

  .align 2
vs_handler:
  csrr  t0, scause
  ori   t0, t0, IN_VS
  jal   t3, check
  bnez  a1, vs_fail
  csrr  t0, sepc
  addi  t0, t0, 4
  csrw  sepc, t0
  sret

# A wrong trap in VS-mode ends the test through an ecall to M-mode.
vs_fail:
  mv    s2, s1
  ecall

  .align 2
m_handler:
  bnez  s2, fail
  csrr  t0, mcause
  jal   t3, check
  bnez  a1, m_fail
  li    t1, CAUSE_VS_ECALL
  beq   t0, t1, done
  csrr  t0, mepc
  addi  t0, t0, 4
  csrw  mepc, t0
  mret

# t0: cause seen, with IN_VS when the trap was taken in VS-mode.
# a1 = 1 if it is not the expected cause of trap number s1.
check:
  addi  s1, s1, 1
  la    t1, expected_causes
  slli  t2, s1, 3
  add   t1, t1, t2
  ld    t1, -8(t1)
  sub   a1, t0, t1
  snez  a1, a1
  jr    t3

done:
  li    t0, MSTATUS_MPV
  csrc  mstatus, t0
  li    t0, 6
  li    a0, 10
  bne   s1, t0, finish
  li    a0, 0
  j     finish

m_fail:
  mv    s2, s1
fail:
  li    t0, MSTATUS_MPV
  csrc  mstatus, t0
  mv    a0, s2
finish:
  tail  exit

  .section .data
  .align 3
expected_causes:
  .dword CAUSE_ILLEGAL_INSTRUCTION | IN_VS
  .dword CAUSE_ILLEGAL_INSTRUCTION | IN_VS
  .dword CAUSE_ILLEGAL_INSTRUCTION | IN_VS
  .dword CAUSE_ILLEGAL_INSTRUCTION | IN_VS
  .dword CAUSE_VIRTUAL_INSTRUCTION
  .dword CAUSE_VS_ECALL
