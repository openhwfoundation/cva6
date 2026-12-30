# Copyright 2026 Thales DIS France SAS
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Contributors:
#   Yannick Casamatta, Thales - Original Author

# A compressed custom instruction accepted by the coprocessor is expanded to
# 32 bits by the CVXIF compressed interface, but it occupies 2 bytes in
# memory. The PC must advance by 2 bytes past it, and the link address of
# a jump that follows depends on the size of the jump only.
#
# cus_cnop is followed by jal, c.jal (c.jalr on RV64), jalr and not-taken
# branches, at both 2-byte alignments. The link registers are checked
# against labels. cus_cadd is checked inside a compressed sequence.
#
# cus_cnop and cus_cadd use the C0 encodings with funct3 = 111. These are
# c.sd on RV64 and c.fsw on RV32F. The test builds on RV64, but it is meant
# for RV32 without F, where these encodings go to the coprocessor.

#include "cvxif_macros.h"

  .globl main
main:
  .option push
  .option norvc

  # ---- cus_cnop, then jal: ra must point after the jal ----
  .option rvc
  cus_cnop
  .option norvc
  jal ra, target1
after_jal1:
  j fail
target1:
  la t0, after_jal1
  bne ra, t0, fail

  # ---- cus_cnop at a 4-byte boundary + 2, then c.jal (c.jalr on RV64) ----
#if __riscv_xlen == 64
  la t1, target2
#endif
  .option rvc
  c.nop
  cus_cnop
#if __riscv_xlen == 64
  c.jalr t1
#else
  c.jal target2
#endif
after_cjal2:
  .option norvc
  j fail
target2:
  la t0, after_cjal2
  bne ra, t0, fail

  # ---- cus_cnop, then jalr ----
  la t1, target3
  .option rvc
  cus_cnop
  .option norvc
  jalr ra, 0(t1)
after_jalr3:
  j fail
target3:
  la t0, after_jalr3
  bne ra, t0, fail

  # ---- cus_cnop, then a not-taken branch: execution must fall through ----
  li t2, 1
  .option rvc
  cus_cnop
  .option norvc
  beqz t2, fail
  .option rvc
  cus_cnop
  cus_cnop
  .option norvc
  beqz t2, fail

  # ---- cus_cadd in a sequence of compressed instructions ----
  li a0, 3
  li a1, 4
  .option rvc
  cus_cadd a0, a1
  c.addi a0, 1
  .option norvc
  li t0, 8
  bne a0, t0, fail

  .option pop

pass:
  li a0, 0x0
  jal exit

fail:
  li a0, 0x1
  jal exit
