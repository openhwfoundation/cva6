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
#   The VS-level timer seen from M-mode, with the hypervisor extension:
#     - henvcfg.STCE is read-only zero while menvcfg.STCE=0 (a write is
#       ignored, and a 1 written earlier reads 0);
#     - with henvcfg.STCE=1, hip.VSTIP is hvip.VSTIP OR the vstimecmp
#       comparison, time + htimedelta >= vstimecmp, and is read-only in hip;
#     - with henvcfg.STCE=0, or menvcfg.STCE=0, hip.VSTIP is hvip.VSTIP
#       alone;
#     - stimecmp does not drive hip.VSTIP, vstimecmp does not drive
#       mip.STIP;
#     - the VS comparison uses time + htimedelta truncated to 64 bits, the S
#       comparison uses time alone.
#   No interrupt is enabled (mie=0): only the pending bits are observed.
#
#   TESTNUM:
#     2  henvcfg.STCE reads 0 after a write while menvcfg.STCE=0
#     3  ... and still 0 once menvcfg.STCE=1 again (the write was ignored)
#     4  henvcfg.STCE is writable with menvcfg.STCE=1
#     5  clearing menvcfg.STCE makes henvcfg.STCE read 0
#     6  vstimecmp = 0: hip.VSTIP set
#     7  hip.VSTIP cannot be cleared through hip
#     8  vstimecmp does not set mip.STIP
#     9  vstimecmp in the future: hip.VSTIP clear
#     10 hip.VSTIP cannot be set through hip
#     11 hvip.VSTIP=1 sets hip.VSTIP (OR with the comparison)
#     12 hvip.VSTIP=0 clears it again
#     13 stimecmp = 0 sets mip.STIP but not hip.VSTIP
#     14 henvcfg.STCE=0: vstimecmp no longer drives hip.VSTIP
#     15 henvcfg.STCE=0: hip.VSTIP follows hvip.VSTIP
#     16 menvcfg.STCE=0 (henvcfg.STCE was 1): vstimecmp no longer drives
#        hip.VSTIP
#     17 menvcfg.STCE=0: hip.VSTIP follows hvip.VSTIP
#   When htimedelta is implemented (a write from M-mode does not trap):
#     18 vstimecmp = 2^62, htimedelta = 0: hip.VSTIP clear
#     19 htimedelta = 2^63: hip.VSTIP set
#     20 stimecmp = 2^62 with htimedelta = 2^63: mip.STIP clear
#     21 htimedelta = -1, vstimecmp = 2^64-1: hip.VSTIP clear (the sum is
#        time - 1, truncated to 64 bits)
#     22 htimedelta = -1, vstimecmp = 0: hip.VSTIP set
#
#   Requires Sstc and RVH, on RV64.  Passes without running anything when
#   misa.H is 0 or on RV32.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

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
  csrw mie, zero
  csrw mideleg, zero
  csrw medeleg, zero
  csrw CSR_HIDELEG, zero
  csrw CSR_HVIP, zero
  li t0, -1
  csrw CSR_STIMECMP, t0
  csrw CSR_VSTIMECMP, t0
  # htimedelta = 0 when it exists, so that the VS comparison uses time
  PROBE(csrw CSR_HTIMEDELTA, zero)
  mv s2, s8                         # NO_TRAP: htimedelta implemented

  # ----------------------------------------------------------------------
  # henvcfg.STCE
  # ----------------------------------------------------------------------
  li TESTNUM, 2
  MENVCFG_STCE_SET
  HENVCFG_STCE_CLR                  # no 1 left from earlier
  MENVCFG_STCE_CLR
  HENVCFG_STCE_SET                  # ignored
  HENVCFG_STCE_READ(a0)
  bnez a0, fail

  li TESTNUM, 3
  MENVCFG_STCE_SET
  HENVCFG_STCE_READ(a0)
  bnez a0, fail

  li TESTNUM, 4
  HENVCFG_STCE_SET
  HENVCFG_STCE_READ(a0)
  li t1, 1
  bne a0, t1, fail

  li TESTNUM, 5
  MENVCFG_STCE_CLR
  HENVCFG_STCE_READ(a0)
  bnez a0, fail
  MENVCFG_STCE_SET
  HENVCFG_STCE_SET

  # ----------------------------------------------------------------------
  # hip.VSTIP: hvip.VSTIP OR (time + htimedelta >= vstimecmp)
  # ----------------------------------------------------------------------
  li TESTNUM, 6
  csrw CSR_VSTIMECMP, zero
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 7
  li t0, MIP_VSTIP_BIT
  csrc CSR_HIP, t0
  STAYS_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 8
  STAYS_CSR_CLR(mip, MIP_STIP)

  li TESTNUM, 9
  li t0, -1
  csrw CSR_VSTIMECMP, t0
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 10
  li t0, MIP_VSTIP_BIT
  csrs CSR_HIP, t0
  STAYS_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 11
  li t0, MIP_VSTIP_BIT
  csrw CSR_HVIP, t0
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 12
  csrw CSR_HVIP, zero
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 13
  csrw CSR_STIMECMP, zero
  WAIT_CSR_SET(mip, MIP_STIP)
  STAYS_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)
  li t0, -1
  csrw CSR_STIMECMP, t0

  # ----------------------------------------------------------------------
  # henvcfg.STCE=0, then menvcfg.STCE=0: back to hvip.VSTIP alone
  # ----------------------------------------------------------------------
  li TESTNUM, 14
  csrw CSR_VSTIMECMP, zero
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)
  HENVCFG_STCE_CLR
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 15
  li t0, MIP_VSTIP_BIT
  csrw CSR_HVIP, t0
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)
  csrw CSR_HVIP, zero
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 16
  HENVCFG_STCE_SET
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)
  MENVCFG_STCE_CLR
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 17
  li t0, MIP_VSTIP_BIT
  csrw CSR_HVIP, t0
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)
  csrw CSR_HVIP, zero
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  MENVCFG_STCE_SET
  HENVCFG_STCE_SET
  li t0, -1
  csrw CSR_VSTIMECMP, t0

  # ----------------------------------------------------------------------
  # htimedelta
  # ----------------------------------------------------------------------
  li t0, NO_TRAP
  bne s2, t0, htimedelta_done       # not implemented

  li TESTNUM, 18
  li t0, 1
  slli t0, t0, 62
  csrw CSR_VSTIMECMP, t0
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 19
  li t0, 1
  slli t0, t0, 63
  csrw CSR_HTIMEDELTA, t0
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 20
  li t0, 1
  slli t0, t0, 62
  csrw CSR_STIMECMP, t0
  STAYS_CSR_CLR(mip, MIP_STIP)
  li t0, -1
  csrw CSR_STIMECMP, t0

  li TESTNUM, 21
  li t0, -1
  csrw CSR_HTIMEDELTA, t0
  csrw CSR_VSTIMECMP, t0
  WAIT_CSR_CLR(CSR_HIP, MIP_VSTIP_BIT)

  li TESTNUM, 22
  csrw CSR_VSTIMECMP, zero
  WAIT_CSR_SET(CSR_HIP, MIP_VSTIP_BIT)

  csrw CSR_HTIMEDELTA, zero
htimedelta_done:
  li t0, -1
  csrw CSR_VSTIMECMP, t0
  HENVCFG_STCE_CLR
  j pass
#else
  j pass
#endif

  TEST_PASSFAIL

#if __riscv_xlen == 64
  SSTC_MTVEC_HANDLER
#endif

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
