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
#   Sstc seen from M-mode:
#     - stimecmp is accessible from M-mode whatever menvcfg.STCE says;
#       stimecmph only exists on RV32, vstimecmp only with the H extension.
#     - with menvcfg.STCE=1, mip.STIP is set exactly when time >= stimecmp
#       (unsigned, 64 bits, equality included) and is read-only;
#     - with menvcfg.STCE=0, mip.STIP is a plain software-writable bit and
#       the comparator no longer drives it; setting STCE again hands it back
#       to the comparator.
#   No interrupt is enabled (mie=0): only the pending bit is observed.
#
#   TESTNUM:
#     2  menvcfg.STCE is 0 after reset (CVA6 resets menvcfg to 0; the
#        specification does not define a reset value)
#     3  M-mode write/readback of stimecmp with menvcfg.STCE=0
#     4  RV64: stimecmph is an illegal instruction
#     5  without H: vstimecmp is an illegal instruction
#     6  with H: M-mode write/readback of vstimecmp with menvcfg.STCE=0
#     7  menvcfg.STCE is writable
#     8  stimecmp > time: mip.STIP clear
#     9  stimecmp = 0: mip.STIP set
#     10 stimecmp = time when written (>=, not >): mip.STIP set
#     11 STCE=1: clearing mip.STIP by software has no effect
#     12 stimecmp in the future again: mip.STIP clear
#     13 STCE=1: setting mip.STIP by software has no effect
#     14 STCE=0: mip.STIP can be set by software
#     15 STCE=0: mip.STIP can be cleared by software
#     16 STCE=0: stimecmp = 0 does not set mip.STIP
#     17 setting STCE again: mip.STIP follows the comparator, not the
#        software value
#     18 RV32: stimecmph takes part in the comparison (2^32 > time)
#     19 RV32: stimecmph = stimecmp = 0 is pending
#
#   Requires Sstc and RVS, on RV32 or RV64.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

#define PATTERN_LO 0x89abcdef
#define PATTERN_HI 0x01234567
#if __riscv_xlen == 64
#define PATTERN 0x0123456789abcdef
#else
#define PATTERN PATTERN_LO
#endif

RVTEST_RVXM
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

  la t0, sstc_mtvec
  csrw mtvec, t0
  csrw mie, zero
  csrw mideleg, zero
  csrw medeleg, zero

  # ----------------------------------------------------------------------
  # Access from M-mode with menvcfg.STCE=0
  # ----------------------------------------------------------------------
  li TESTNUM, 2
  MENVCFG_STCE_READ(a0)
  bnez a0, fail
  MENVCFG_STCE_CLR

  li TESTNUM, 3
  li t0, PATTERN
  PROBE(csrw CSR_STIMECMP, t0)
  li t1, NO_TRAP
  bne s8, t1, fail
  csrr a0, CSR_STIMECMP
  bne a0, t0, fail
#if __riscv_xlen == 32
  li t0, PATTERN_HI
  csrw CSR_STIMECMPH, t0
  csrr a0, CSR_STIMECMPH
  bne a0, t0, fail
#else
  li TESTNUM, 4
  PROBE(csrr a0, CSR_STIMECMPH)
  li t1, ILL
  bne s8, t1, fail
#endif

  # vstimecmp exists only with the hypervisor extension
  csrr t0, misa
  srli t0, t0, 7                    # misa.H
  andi t0, t0, 1
  bnez t0, with_h
  li TESTNUM, 5
  PROBE(csrr a0, CSR_VSTIMECMP)
  li t1, ILL
  bne s8, t1, fail
  j vstimecmp_done
with_h:
  li TESTNUM, 6
  li t0, PATTERN
  PROBE(csrw CSR_VSTIMECMP, t0)
  li t1, NO_TRAP
  bne s8, t1, fail
  csrr a0, CSR_VSTIMECMP
  bne a0, t0, fail
  TIMECMP_SET_NEVER(CSR_VSTIMECMP, CSR_VSTIMECMPH)
vstimecmp_done:

  # ----------------------------------------------------------------------
  # menvcfg.STCE=1: mip.STIP follows time >= stimecmp
  # ----------------------------------------------------------------------
  li TESTNUM, 7
  MENVCFG_STCE_SET
  MENVCFG_STCE_READ(a0)
  li t1, 1
  bne a0, t1, fail

  li TESTNUM, 8
  TIMECMP_SET_MTIME_PLUS(CSR_STIMECMP, CSR_STIMECMPH, 0x100000)
  WAIT_CSR_CLR(mip, MIP_STIP)

  li TESTNUM, 9
  TIMECMP_SET_ZERO(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_SET(mip, MIP_STIP)

  li TESTNUM, 10
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_CLR(mip, MIP_STIP)
  TIMECMP_SET_MTIME_PLUS(CSR_STIMECMP, CSR_STIMECMPH, 0)
  WAIT_CSR_SET(mip, MIP_STIP)

  # read-only while STCE=1
  li TESTNUM, 11
  li t0, MIP_STIP
  csrc mip, t0
  STAYS_CSR_SET(mip, MIP_STIP)

  li TESTNUM, 12
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  WAIT_CSR_CLR(mip, MIP_STIP)

  li TESTNUM, 13
  li t0, MIP_STIP
  csrs mip, t0
  STAYS_CSR_CLR(mip, MIP_STIP)

  # ----------------------------------------------------------------------
  # menvcfg.STCE=0: mip.STIP is a software bit again
  # ----------------------------------------------------------------------
  li TESTNUM, 14
  MENVCFG_STCE_CLR
  li t0, MIP_STIP
  csrs mip, t0
  csrr a0, mip
  and a0, a0, t0
  beqz a0, fail

  li TESTNUM, 15
  csrc mip, t0
  csrr a0, mip
  and a0, a0, t0
  bnez a0, fail

  li TESTNUM, 16
  TIMECMP_SET_ZERO(CSR_STIMECMP, CSR_STIMECMPH)
  STAYS_CSR_CLR(mip, MIP_STIP)

  # software value 1, comparator not pending: setting STCE clears STIP
  li TESTNUM, 17
  li t0, MIP_STIP
  csrs mip, t0
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  MENVCFG_STCE_SET
  WAIT_CSR_CLR(mip, MIP_STIP)
  # leave the software bit cleared
  MENVCFG_STCE_CLR
  li t0, MIP_STIP
  csrc mip, t0
  MENVCFG_STCE_SET

#if __riscv_xlen == 32
  # ----------------------------------------------------------------------
  # RV32: the comparison uses all 64 bits.  stimecmph=1, stimecmp=0 is
  # 2^32, in the future; comparing the low half alone would see 0.
  # ----------------------------------------------------------------------
  li TESTNUM, 18
  li t0, -1
  csrw CSR_STIMECMP, t0
  li t0, 1
  csrw CSR_STIMECMPH, t0
  csrw CSR_STIMECMP, zero
  STAYS_CSR_CLR(mip, MIP_STIP)

  li TESTNUM, 19
  csrw CSR_STIMECMPH, zero
  WAIT_CSR_SET(mip, MIP_STIP)
#endif

  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  j pass

  TEST_PASSFAIL

  SSTC_MTVEC_HANDLER

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
