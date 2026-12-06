# ------------------------------------------------------------------------------
#   hfence-rd-non-zero-rv64.S
#
#   Issue #3462. In VS-mode (V=1), a well-formed HFENCE.VVMA or HFENCE.GVMA
#   raises a virtual instruction exception (22). With rd != 0 the encoding is
#   reserved: the instruction is not HS-qualified, so it raises an illegal
#   instruction exception (2) (hypervisor specification, "Traps").
#     1. hfence.vvma with rd = 1: mcause 2
#     2. hfence.gvma with rd = 1: mcause 2
#     3. hfence.vvma:             mcause 22
#     4. hfence.gvma:             mcause 22
#   Each trap goes to M-mode (medeleg = 0). The handler of the test returns to
#   VS-mode at the next instruction: the trap wrote MPP = S and MPV = 1. The
#   last trap is an ecall from VS-mode, which ends the test in M-mode.
#   The exit code is the number of the failing check, 10 for a wrong number
#   of traps.
# ------------------------------------------------------------------------------

  .equ CAUSE_ILLEGAL_INSTRUCTION, 2
  .equ CAUSE_VIRTUAL_INSTRUCTION, 22
  .equ CAUSE_VS_ECALL,            10
  .equ MSTATUS_MPP,               0x0000000000001800
  .equ MSTATUS_MPP_S,             0x0000000000000800
  .equ MSTATUS_MPV,               0x0000008000000000

  .section  .text
  .option   norvc
  .globl    main

main:
  la    t0, trap_handler
  csrw  mtvec, t0
  csrw  medeleg, zero
  csrw  hedeleg, zero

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
  la    t0, test
  csrw  mepc, t0
  mret

test:
  .word 0x220000f3              # 1. hfence.vvma zero, zero with rd = 1
  .word 0x620000f3              # 2. hfence.gvma zero, zero with rd = 1
  hfence.vvma                   # 3. well formed
  hfence.gvma                   # 4. well formed
  ecall                         # 5. back to M-mode
1:
  j     1b

  .align 2
trap_handler:
  addi  s1, s1, 1
  csrr  t0, mcause
  la    t1, expected_causes
  slli  t2, s1, 3
  add   t1, t1, t2
  ld    t1, -8(t1)
  bne   t0, t1, fail
  li    t1, CAUSE_VS_ECALL
  beq   t0, t1, done
  csrr  t0, mepc
  addi  t0, t0, 4
  csrw  mepc, t0
  mret

done:
  li    t0, MSTATUS_MPV
  csrc  mstatus, t0
  li    t0, 5
  li    a0, 10
  bne   s1, t0, finish
  li    a0, 0
  j     finish

fail:
  mv    a0, s1
finish:
  tail  exit

  .section .data
  .align 3
expected_causes:
  .dword CAUSE_ILLEGAL_INSTRUCTION
  .dword CAUSE_ILLEGAL_INSTRUCTION
  .dword CAUSE_VIRTUAL_INSTRUCTION
  .dword CAUSE_VIRTUAL_INSTRUCTION
  .dword CAUSE_VS_ECALL
