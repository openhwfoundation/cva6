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
#   The timer seen from VS-mode, with menvcfg.STCE, mcounteren.TM,
#   henvcfg.STCE and hcounteren.TM set and the VS timer interrupt delegated
#   to VS-mode (hideleg.VSTI):
#     - stimecmp reads and writes vstimecmp, never the HS-mode stimecmp;
#     - sip.STIP is hip.VSTIP: set when time + htimedelta >= vstimecmp, and
#       read-only;
#     - the interrupt is masked by vsstatus.SIE=0, taken in VS-mode with
#       vscause = supervisor timer interrupt (code 5, not 6) when it is set,
#       and cleared by the handler's stimecmp write;
#     - in VU-mode it is taken even with vsstatus.SIE=0.
#   The VS-mode handler (sstc_stvec, through vstvec) counts the interrupt in
#   s6 and keeps vscause in s5 and vsip in s4.  The bodies end with an ecall
#   to M-mode.
#
#   TESTNUM:
#     2  VS-mode read of stimecmp returns vstimecmp
#     3  VS-mode write of stimecmp, read back
#     4  VS-mode sip.STIP set when stimecmp (vstimecmp) = 0
#     5  VS-mode sip.STIP cannot be cleared
#     6  VS-mode sip.STIP cleared when stimecmp is in the future
#     7  no interrupt with sie.STIE=1 and vsstatus.SIE=0
#     8  interrupt taken in VS-mode with vsstatus.SIE=1
#     9  vscause is supervisor timer interrupt
#     10 sip.STIP was set in the handler
#     11 sip.STIP cleared by the stimecmp write of the handler
#     12 the VS-mode body ran in VS-mode (ecall cause)
#     13 HS-mode stimecmp unchanged by the VS-mode writes
#     14 vstimecmp holds the value the VS-mode handler wrote
#     15 interrupt taken in VU-mode with vsstatus.SIE=0
#     16 the VU-mode body ran in VU-mode (ecall cause and MPV)
#     17 vscause is supervisor timer interrupt
#     18 hip.VSTIP cleared by the handler
#
#   Requires Sstc and RVH, on RV64.  Passes without running anything when
#   misa.H is 0 or on RV32.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

#define VS_PATTERN1 0x1122334455667788
#define VS_PATTERN2 0x8877665544332211

RVTEST_RVXM
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

#if __riscv_xlen == 64
  csrr t0, misa
  srli t0, t0, 7                    # misa.H
  andi t0, t0, 1
  beqz t0, pass                     # no hypervisor extension: nothing to test

  la t0, sstc_mtvec
  csrw mtvec, t0
  la t0, sstc_stvec
  csrw CSR_VSTVEC, t0
  csrw medeleg, zero
  csrw mideleg, zero
  csrw mie, zero
  csrw CSR_HEDELEG, zero
  li t0, MIP_VSTIP_BIT
  csrw CSR_HIDELEG, t0
  csrw CSR_HVIP, zero
  csrw CSR_VSATP, zero
  csrw CSR_HGATP, zero
  csrci CSR_VSSTATUS, SSTATUS_SIE
  PROBE(csrw CSR_HTIMEDELTA, zero)  # when implemented

  MENVCFG_STCE_SET
  csrsi mcounteren, MCOUNTEREN_TM
  HENVCFG_STCE_SET
  csrsi CSR_HCOUNTEREN, MCOUNTEREN_TM
  li t0, -1
  csrw CSR_STIMECMP, t0
  li t0, VS_PATTERN1
  csrw CSR_VSTIMECMP, t0
  li s6, 0

  # ----------------------------------------------------------------------
  # VS-mode
  # ----------------------------------------------------------------------
  li a0, 1                          # MPP = S
  li a1, 1                          # MPV = 1
  ENTER_LOWER(a0, a1, vs_body, vs_done)

vs_body:
  li TESTNUM, 2
  csrr a1, CSR_STIMECMP
  li a2, VS_PATTERN1
  bne a1, a2, fail

  li TESTNUM, 3
  li a2, VS_PATTERN2
  csrw CSR_STIMECMP, a2
  csrr a1, CSR_STIMECMP
  bne a1, a2, fail

  li TESTNUM, 4
  csrw CSR_STIMECMP, zero
  WAIT_CSR_SET(sip, MIP_STIP)

  li TESTNUM, 5
  li a1, MIP_STIP
  csrc sip, a1
  STAYS_CSR_SET(sip, MIP_STIP)

  li TESTNUM, 6
  li a1, -1
  csrw CSR_STIMECMP, a1
  WAIT_CSR_CLR(sip, MIP_STIP)

  # pending again, vsstatus.SIE=0
  li TESTNUM, 7
  csrw CSR_STIMECMP, zero
  WAIT_CSR_SET(sip, MIP_STIP)
  li a1, MIP_STIP
  csrs sie, a1
  NO_IRQ

  li TESTNUM, 8
  csrsi sstatus, SSTATUS_SIE
  WAIT_IRQ
  csrci sstatus, SSTATUS_SIE
  li a1, MIP_STIP
  csrc sie, a1

  li TESTNUM, 9
  li a1, S_TIMER_IRQ
  bne s5, a1, fail

  li TESTNUM, 10
  andi a1, s4, MIP_STIP
  beqz a1, fail

  li TESTNUM, 11
  WAIT_CSR_CLR(sip, MIP_STIP)

  ecall
  j fail

vs_done:
  li TESTNUM, 12
  li t0, CAUSE_VS_ECALL
  bne s10, t0, fail

  li TESTNUM, 13
  csrr a0, CSR_STIMECMP
  li t0, -1
  bne a0, t0, fail

  li TESTNUM, 14
  csrr a0, CSR_VSTIMECMP
  bne a0, t0, fail

  # ----------------------------------------------------------------------
  # VU-mode: the interrupt is pending and enabled (hie.VSTIE),
  # vsstatus.SIE=0.  It is taken on entry to VU-mode.
  # ----------------------------------------------------------------------
  li s6, 0
  li s5, 0
  csrci CSR_VSSTATUS, SSTATUS_SIE
  li t0, MIP_VSTIP_BIT
  csrs mie, t0                      # hie.VSTIE, seen as vsie.STIE
  csrw CSR_VSTIMECMP, zero
  li TESTNUM, 15
  li a0, 0                          # MPP = U
  li a1, 1                          # MPV = 1
  ENTER_LOWER(a0, a1, vu_body, vu_done)

vu_body:
  WAIT_IRQ
  ecall
  j fail

vu_done:
  csrw mie, zero
  li TESTNUM, 16
  li t0, CAUSE_USER_ECALL
  bne s10, t0, fail
  srli t0, s7, MSTATUS_MPV_BIT
  andi t0, t0, 1
  beqz t0, fail

  li TESTNUM, 15
  beqz s6, fail

  li TESTNUM, 17
  li t0, S_TIMER_IRQ
  bne s5, t0, fail

  li TESTNUM, 18
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  csrw CSR_HIDELEG, zero
  HENVCFG_STCE_CLR
  j pass
#else
  j pass
#endif

  TEST_PASSFAIL

#if __riscv_xlen == 64
  SSTC_MTVEC_HANDLER
  SSTC_STVEC_HANDLER
#endif

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
