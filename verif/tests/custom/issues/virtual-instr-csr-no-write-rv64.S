# See LICENSE for license details.

#*****************************************************************************
# virtual-instr-csr-no-write-rv64.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3398.
#
# In VS-mode, an access to a CSR that needs HS-mode privilege (here
# vsscratch and hstatus) raises a virtual-instruction exception (cause 22).
# Like any trapping instruction, it must not change the CSR.
#
# For each case, M-mode sets the CSR, enters VS-mode through mret
# (MPP=S, MPV=1), and the CSR instruction traps back to M-mode (no
# delegation). The handler checks mcause, mepc and that the CSR still holds
# the value M-mode wrote.

  .section .text
  .align 2
  .option norvc

  .equ MSTATUS_MPP_MASK, 0x0000000000001800
  .equ MSTATUS_MPP_S,    0x0000000000000800
  .equ MSTATUS_MPV,      0x0000008000000000
  .equ HSTATUS_VTW,      0x0000000000200000
  .equ CAUSE_VIRT_INSTR, 22

  .globl main
main:
  # PMP: S-mode may access everything
  li      t0, -1
  csrw    pmpaddr0, t0
  li      t0, 0x1f
  csrw    pmpcfg0, t0

  la      t0, trap_handler
  csrw    mtvec, t0
  csrw    medeleg, zero
  csrw    mideleg, zero
  csrw    hedeleg, zero
  csrw    hideleg, zero

  # 1. csrw vsscratch from VS-mode
  li      t0, 0x55
  csrw    vsscratch, t0
  li      s5, 0xaa
  la      s3, vs_vsscratch
  la      s4, check_vsscratch
  j       enter_vs

check_vsscratch:
  csrr    t0, vsscratch
  li      t1, 0x55
  bne     t0, t1, fail_2

  # 2. csrs hstatus.VTW from VS-mode
  li      t0, HSTATUS_VTW
  csrc    hstatus, t0
  li      s5, HSTATUS_VTW
  la      s3, vs_hstatus
  la      s4, check_hstatus
  j       enter_vs

check_hstatus:
  csrr    t0, hstatus
  li      t1, HSTATUS_VTW
  and     t0, t0, t1
  bnez    t0, fail_3

  li      a0, 0
  j       finish

  # mret to s3 in VS-mode
enter_vs:
  csrw    mepc, s3
  li      t0, MSTATUS_MPP_MASK
  csrc    mstatus, t0
  li      t0, MSTATUS_MPP_S | MSTATUS_MPV
  csrs    mstatus, t0
  mret

vs_vsscratch:
  csrw    vsscratch, s5
  j       fail_4

vs_hstatus:
  csrs    hstatus, s5
  j       fail_4

  .align 2
trap_handler:
  csrr    t0, mcause
  li      t1, CAUSE_VIRT_INSTR
  bne     t0, t1, fail_5
  csrr    t0, mepc
  bne     t0, s3, fail_5
  csrr    t0, mstatus
  li      t1, MSTATUS_MPV
  and     t0, t0, t1
  beqz    t0, fail_5
  # back to M-mode
  li      t0, MSTATUS_MPP_MASK
  csrs    mstatus, t0
  li      t0, MSTATUS_MPV
  csrc    mstatus, t0
  csrw    mepc, s4
  mret

fail_2:
  # vsscratch was written by the trapping csrw
  li      a0, 2
  j       finish
fail_3:
  # hstatus.VTW was set by the trapping csrs
  li      a0, 3
  j       finish
fail_4:
  # the CSR access did not trap
  li      a0, 4
  j       finish
fail_5:
  # wrong cause, mepc or source mode
  li      a0, 5
finish:
  jal     exit
