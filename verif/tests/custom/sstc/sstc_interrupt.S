# Copyright 2026 Thales France
# SPDX-License-Identifier: SHL-0.51
#
# Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
# (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
# Unless required by applicable law or agreed to in writing, software, hardware and materials
# distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
# CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.
#
# Contributors:
#   Téo Biton, Thales - Original Author
#
#   The supervisor timer interrupt driven by stimecmp, with menvcfg.STCE=1,
#   mcounteren.TM=1 and the interrupt delegated to S-mode (mideleg.STI):
#     - S-mode sees sip.STIP follow time >= stimecmp, and cannot write it;
#     - in S-mode the interrupt is masked by sstatus.SIE=0 and by
#       sie.STIE=0, and taken when both are set, with scause = interrupt 5;
#     - the S-mode handler clears it by writing stimecmp;
#     - in U-mode it is taken even with sstatus.SIE=0.
#   The S-mode handler (sstc_stvec) counts the interrupt in s6 and keeps
#   scause in s5 and sip in s4.  The bodies end with an ecall to M-mode.
#
#   TESTNUM:
#     2  S-mode: sip.STIP set when stimecmp = 0
#     3  S-mode: sip.STIP cannot be cleared
#     4  S-mode: sip.STIP cleared when stimecmp is in the future
#     5  no interrupt with sie.STIE=1 and sstatus.SIE=0
#     6  no interrupt with sstatus.SIE=1 and sie.STIE=0
#     7  interrupt taken with both set
#     8  scause is supervisor timer interrupt
#     9  sip.STIP was set in the handler
#     10 sip.STIP cleared by the stimecmp write of the handler
#     11 the S-mode body ran in S-mode (ecall cause)
#     12 the U-mode body ran in U-mode (ecall cause)
#     13 interrupt taken in U-mode with sstatus.SIE=0
#     14 scause is supervisor timer interrupt
#     15 mip.STIP cleared by the handler
#
#   Requires Sstc, RVS and RVU, on RV32 or RV64.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

RVTEST_RVXM
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

  la t0, sstc_mtvec
  csrw mtvec, t0
  la t0, sstc_stvec
  csrw stvec, t0
  csrw medeleg, zero
  li t0, MIP_STIP
  csrw mideleg, t0
  csrw mie, zero
  csrci mstatus, MSTATUS_SIE

  MENVCFG_STCE_SET
  csrsi mcounteren, MCOUNTEREN_TM
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  li s6, 0

  # ----------------------------------------------------------------------
  # S-mode
  # ----------------------------------------------------------------------
  li a0, 1                          # MPP = S
  li a1, 0
  ENTER_LOWER(a0, a1, s_body, s_done)

s_body:
  li TESTNUM, 2
  TIMECMP_SET_ZERO(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_SET(sip, MIP_STIP)

  li TESTNUM, 3
  li a1, MIP_STIP
  csrc sip, a1
  STAYS_CSR_SET(sip, MIP_STIP)

  li TESTNUM, 4
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_CLR(sip, MIP_STIP)

  # pending again, interrupt not yet enabled
  li TESTNUM, 5
  TIMECMP_SET_ZERO(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_SET(sip, MIP_STIP)
  li a1, MIP_STIP
  csrs sie, a1
  NO_IRQ

  li TESTNUM, 6
  li a1, MIP_STIP
  csrc sie, a1
  csrsi sstatus, SSTATUS_SIE
  NO_IRQ

  li TESTNUM, 7
  li a1, MIP_STIP
  csrs sie, a1
  WAIT_IRQ
  csrci sstatus, SSTATUS_SIE
  li a1, MIP_STIP
  csrc sie, a1

  li TESTNUM, 8
  li a1, S_TIMER_IRQ
  bne s5, a1, fail

  li TESTNUM, 9
  andi a1, s4, MIP_STIP
  beqz a1, fail

  li TESTNUM, 10
  WAIT_CSR_CLR(sip, MIP_STIP)

  ecall
  j fail

s_done:
  li TESTNUM, 11
  li t0, CAUSE_SUPERVISOR_ECALL
  bne s10, t0, fail

  # ----------------------------------------------------------------------
  # U-mode: the interrupt is pending and enabled in sie, sstatus.SIE=0.
  # It is taken on entry to U-mode.
  # ----------------------------------------------------------------------
  li s6, 0
  li s5, 0
  csrci mstatus, MSTATUS_SIE
  li t0, MIP_STIP
  csrs mie, t0                      # sie.STIE (delegated)
  TIMECMP_SET_ZERO(CSR_STIMECMP, CSR_STIMECMPH)
  li TESTNUM, 13
  li a0, 0                          # MPP = U
  li a1, 0
  ENTER_LOWER(a0, a1, u_body, u_done)

u_body:
  WAIT_IRQ
  ecall
  j fail

u_done:
  csrw mie, zero
  li TESTNUM, 12
  li t0, CAUSE_USER_ECALL
  bne s10, t0, fail

  li TESTNUM, 13
  beqz s6, fail

  li TESTNUM, 14
  li t0, S_TIMER_IRQ
  bne s5, t0, fail

  li TESTNUM, 15
  WAIT_CSR_CLR(mip, MIP_STIP)

  j pass

  TEST_PASSFAIL

  SSTC_MTVEC_HANDLER
  SSTC_STVEC_HANDLER

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
