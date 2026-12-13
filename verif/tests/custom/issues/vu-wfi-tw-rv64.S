# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# ------------------------------------------------------------------------------
#   vu-wfi-tw-rv64.S
#
#   Regression test for CVA6 issue #3303.
#
#   When mstatus.TW=1, WFI in any mode less privileged than M raises an
#   illegal-instruction exception (cause 2) if it does not complete within
#   a bounded time (privileged spec, mstatus.TW). This includes VU-mode:
#   the Hypervisor chapter lists WFI in VU-mode as a virtual-instruction
#   case (cause 22) only when mstatus.TW=0.
#
#   Each case enters a mode through mret and runs WFI. The trap handler
#   checks mcause, mepc and the previous mode (MPP, MPV), then goes back to
#   M-mode for the next case.
#     2: VU-mode, TW=1          -> 2
#     3: VU-mode, TW=0          -> 22
#     4: VS-mode, TW=1, VTW=1   -> 2
#     5: VS-mode, TW=0, VTW=1   -> 22
#     6: U-mode,  TW=1          -> 2
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"

#define HSTATUS_VTW       (1 << 21)
#define MSTATUS_MPV_BIT   39

#define CAUSE_ILLEGAL     2
#define CAUSE_VIRTUAL     22

# Runs code at insn in mode (mpp, mpv) and expects a trap with the given
# cause at epc, then continues after the macro in M-mode.
#define RUN_CASE(num, mpp, mpv, insn, epc, cause) \
  li TESTNUM, num;                                \
  li s2, cause;                                   \
  la s3, epc;                                     \
  la s4, 1f;                                      \
  li s5, mpv;                                     \
  li s6, mpp;                                     \
  la t0, insn;                                    \
  j enter;                                        \
1:

RVTEST_RV64M
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

  la t0, mtvec_handler
  csrw mtvec, t0
  li s7, MSTATUS_TW
  li s8, HSTATUS_VTW

  csrs mstatus, s7
  RUN_CASE(2, PRV_U, 1, wfi0, wfi0, CAUSE_ILLEGAL)
  csrc mstatus, s7
  RUN_CASE(3, PRV_U, 1, wfi1, wfi1, CAUSE_VIRTUAL)
  csrs mstatus, s7
  csrs CSR_HSTATUS, s8
  RUN_CASE(4, PRV_S, 1, wfi2, wfi2, CAUSE_ILLEGAL)
  csrc mstatus, s7
  RUN_CASE(5, PRV_S, 1, wfi3, wfi3, CAUSE_VIRTUAL)
  csrc CSR_HSTATUS, s8
  csrs mstatus, s7
  RUN_CASE(6, PRV_U, 0, wfi4, wfi4, CAUSE_ILLEGAL)
  j pass

# mret to t0 with mstatus.MPP = s6 and mstatus.MPV = s5.
enter:
  csrw mepc, t0
  li t1, (3 << 11)
  csrc mstatus, t1
  slli t1, s6, 11
  csrs mstatus, t1
  li t1, 1
  slli t1, t1, MSTATUS_MPV_BIT
  csrc mstatus, t1
  slli t1, s5, MSTATUS_MPV_BIT
  csrs mstatus, t1
  mret

wfi0:
  wfi
  j fail
wfi1:
  wfi
  j fail
wfi2:
  wfi
  j fail
wfi3:
  wfi
  j fail
wfi4:
  wfi
  j fail

  TEST_PASSFAIL

  .align 8
  .global mtvec_handler
mtvec_handler:
  csrr t0, mcause
  bne t0, s2, fail
  csrr t0, mepc
  bne t0, s3, fail
  csrr t0, mstatus
  srli t1, t0, MSTATUS_MPV_BIT
  andi t1, t1, 1
  bne t1, s5, fail
  srli t1, t0, 11
  andi t1, t1, 3
  bne t1, s6, fail
  # back to M-mode with V=0 at s4
  li t1, 1
  slli t1, t1, MSTATUS_MPV_BIT
  csrc mstatus, t1
  li t1, (3 << 11)
  csrs mstatus, t1
  csrw mepc, s4
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
