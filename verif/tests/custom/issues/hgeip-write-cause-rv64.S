# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# ------------------------------------------------------------------------------
#   hgeip-write-cause-rv64.S
#
#   Regression test for CVA6 issue #3695.
#
#   hgeip (0xE12) is a read-only hypervisor CSR (bits 11:10 = 11). A write
#   to it is illegal in every mode, so it is not HS-qualified and raises an
#   illegal-instruction exception (cause 2) also when V=1 (Hypervisor
#   chapter, "Virtual instruction"). A read is legal in HS-mode, so from
#   VS-mode or VU-mode it raises a virtual-instruction exception (cause 22).
#
#   Each case enters a mode through mret and runs one CSR instruction
#   followed by an ecall. The trap handler checks mcause, mepc and the
#   previous mode (MPP, MPV), then goes back to M-mode for the next case.
#     2: HS-mode write -> 2       3: HS-mode read  -> no trap (ecall, 9)
#     4: VS-mode write -> 2       5: VS-mode read  -> 22
#     6: VU-mode write -> 2       7: VU-mode read  -> 22
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"

#define MSTATUS_MPV_BIT   39

#define CAUSE_ILLEGAL     2
#define CAUSE_ECALL_HS    9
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

  RUN_CASE(2, PRV_S, 0, wr0, wr0,     CAUSE_ILLEGAL)
  RUN_CASE(3, PRV_S, 0, rd0, rd0_ecall, CAUSE_ECALL_HS)
  RUN_CASE(4, PRV_S, 1, wr1, wr1,     CAUSE_ILLEGAL)
  RUN_CASE(5, PRV_S, 1, rd1, rd1,     CAUSE_VIRTUAL)
  RUN_CASE(6, PRV_U, 1, wr2, wr2,     CAUSE_ILLEGAL)
  RUN_CASE(7, PRV_U, 1, rd2, rd2,     CAUSE_VIRTUAL)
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

wr0:
  csrw CSR_HGEIP, zero
  ecall
rd0:
  csrr t0, CSR_HGEIP
rd0_ecall:
  ecall
wr1:
  csrw CSR_HGEIP, zero
  ecall
rd1:
  csrr t0, CSR_HGEIP
  ecall
wr2:
  csrw CSR_HGEIP, zero
  ecall
rd2:
  csrr t0, CSR_HGEIP
  ecall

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
