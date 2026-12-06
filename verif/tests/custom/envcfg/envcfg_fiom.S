# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#=======================================================================
#  menvcfg, senvcfg and henvcfg each have their own FIOM bit
#-----------------------------------------------------------------------
# Test Description:
#
# From M-mode, set FIOM in one of the three envcfg CSRs at a time and
# check that the other two still read FIOM = 0.
#=======================================================================

#include "riscv_test.h"
#include "test_macros.h"

.option arch, +h

#define CSR_SENVCFG  0x10A
#define CSR_HENVCFG  0x60A
#define CSR_MENVCFG  0x30A
#define FIOM         1

RVTEST_RV64M
RVTEST_CODE_BEGIN

  csrci CSR_MENVCFG, FIOM
  csrci CSR_SENVCFG, FIOM
  csrci CSR_HENVCFG, FIOM

  # senvcfg.FIOM = 1: menvcfg and henvcfg keep FIOM = 0
  li TESTNUM, 1
  csrsi CSR_SENVCFG, FIOM
  csrr t0, CSR_SENVCFG
  andi t0, t0, FIOM
  beqz t0, fail
  csrr t0, CSR_MENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrr t0, CSR_HENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrci CSR_SENVCFG, FIOM

  # henvcfg.FIOM = 1: menvcfg and senvcfg keep FIOM = 0
  li TESTNUM, 2
  csrsi CSR_HENVCFG, FIOM
  csrr t0, CSR_HENVCFG
  andi t0, t0, FIOM
  beqz t0, fail
  csrr t0, CSR_MENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrr t0, CSR_SENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrci CSR_HENVCFG, FIOM

  # menvcfg.FIOM = 1: senvcfg and henvcfg keep FIOM = 0
  li TESTNUM, 3
  csrsi CSR_MENVCFG, FIOM
  csrr t0, CSR_MENVCFG
  andi t0, t0, FIOM
  beqz t0, fail
  csrr t0, CSR_SENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrr t0, CSR_HENVCFG
  andi t0, t0, FIOM
  bnez t0, fail
  csrci CSR_MENVCFG, FIOM

  j pass

  TEST_PASSFAIL

RVTEST_CODE_END

RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
