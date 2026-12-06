# ------------------------------------------------------------------------------
# Copyright 2026 Thales France
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Daniel Gracia Perez (daniel.gracia-perez@thalesgroup.com)
# ------------------------------------------------------------------------------
# rv32_hpm_shadow.S
#
# On RV32 the user shadows hpmcounter3h-8h return the high half of the machine
# counters mhpmcounter3h-8h.
#
# The test freezes counters 3-8, writes distinct low and high values, and
# reads the machine counters and the user shadows from M-mode. M-mode access
# does not depend on mcounteren or scounteren, and it uses the same read path
# as the U-mode access in issue #3323.
#
# TESTNUM is the counter number when a check fails.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"

.macro CHECK_COUNTER num, lo, hi
  li    TESTNUM, \num
  li    t0, \lo
  csrw  mhpmcounter\num, t0
  li    t0, \hi
  csrw  mhpmcounter\num\()h, t0
  csrr  t1, mhpmcounter\num
  li    t2, \lo
  bne   t1, t2, fail
  csrr  t1, mhpmcounter\num\()h
  li    t2, \hi
  bne   t1, t2, fail
  csrr  t1, hpmcounter\num
  li    t2, \lo
  bne   t1, t2, fail
  csrr  t1, hpmcounter\num\()h
  li    t2, \hi
  bne   t1, t2, fail
.endm

RVTEST_RV32M
RVTEST_CODE_BEGIN

  # Freeze HPM3-8. Bits 3-8 of mcountinhibit select mhpmcounter3-8, and bit 1
  # is read-only zero because mtime cannot be inhibited.
  li    t0, 0x1f8
  csrw  mcountinhibit, t0

  CHECK_COUNTER 3, 0x11110003, 0xaaaa0003
  CHECK_COUNTER 4, 0x11110004, 0xaaaa0004
  CHECK_COUNTER 5, 0x11110005, 0xaaaa0005
  CHECK_COUNTER 6, 0x11110006, 0xaaaa0006
  CHECK_COUNTER 7, 0x11110007, 0xaaaa0007
  CHECK_COUNTER 8, 0x11110008, 0xaaaa0008

  TEST_PASSFAIL

RVTEST_CODE_END

RVTEST_DATA_BEGIN
RVTEST_DATA_END
