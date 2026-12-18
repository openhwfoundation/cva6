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
#   Access rules of stimecmp/stimecmph from S-mode and U-mode, for the four
#   combinations of menvcfg.STCE and mcounteren.TM:
#     - S-mode: allowed when both are 1, otherwise an illegal instruction;
#     - U-mode: always an illegal instruction (stimecmp is a supervisor CSR);
#     - stimecmph only exists on RV32: on RV64 it is always illegal.
#   A read that does not trap returns the value M-mode wrote, a write that
#   traps leaves the register unchanged.
#
#   Each row of access_table runs the same body in one mode, with one
#   configuration.  No exception is delegated: the M-mode handler records the
#   cause in s8, skips the access and returns to the mode under test.  The
#   body ends with an ecall, whose cause also proves the mode it ran in.  On
#   a target with H, S-mode is HS-mode; henvcfg and hcounteren do not apply
#   to it (sstc_h_csr_access covers VS-mode and VU-mode).
#
#   TESTNUM = 16 * (row + 1) + check, the rows in table order:
#     check 0 read stimecmp: cause     1 read stimecmp: value
#           2 write stimecmp: cause    3 read stimecmph: cause
#           4 read stimecmph: value    5 write stimecmph: cause
#           6 cause of the closing ecall (mode)
#           7 stimecmp after the body  8 stimecmph after the body (RV32)
#
#   Requires Sstc, RVS and RVU, on RV32 or RV64.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

#if __riscv_xlen == 64
#define SENT_LO 0x3c3c00003c3c1111   // stimecmp before the body
#define SENT_HI 0
#define W_LO    0x5a5a00005a5a5a01   // value the body writes
#define W_HI    0
#define HI(x)   ILL                  // stimecmph does not exist
#else
#define SENT_LO 0x3c3c1111
#define SENT_HI 0x3c3c0000
#define W_LO    0x5a5a5a01
#define W_HI    0x5a5a0002
#define HI(x)   x
#endif

#define OK NO_TRAP
#define MODE_S 1  // mstatus.MPP
#define MODE_U 0

// columns of a row
#define C_STCE   0
#define C_TM     1
#define C_MPP    2
#define C_ECALL  3
#define C_R      4
#define C_W      5
#define C_RH     6
#define C_WH     7
#define C_FIN    8
#define C_FINH   9
#define ROW_WORDS 10
#define COL(c) c * REGBYTES

RVTEST_RVXM
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

  la t0, sstc_mtvec
  csrw mtvec, t0
  csrw mie, zero
  csrw mideleg, zero
  csrw medeleg, zero

  la s3, access_table
  li s9, 16

row_loop:
  # menvcfg.STCE and mcounteren.TM of the row
  MENVCFG_STCE_CLR
  LREG a0, COL(C_STCE)(s3)
  beqz a0, 1f
  MENVCFG_STCE_SET
1:
  csrci mcounteren, MCOUNTEREN_TM
  LREG a0, COL(C_TM)(s3)
  beqz a0, 2f
  csrsi mcounteren, MCOUNTEREN_TM
2:
  # sentinel in stimecmp, from M-mode
#if __riscv_xlen == 32
  li t0, -1
  csrw CSR_STIMECMP, t0
  li t0, SENT_HI
  csrw CSR_STIMECMPH, t0
#endif
  li t0, SENT_LO
  csrw CSR_STIMECMP, t0

  LREG a0, COL(C_MPP)(s3)
  li a1, 0
  ENTER_LOWER(a0, a1, access_body, access_done)

access_done:
  addi TESTNUM, s9, 6
  LREG a0, COL(C_ECALL)(s3)
  bne s10, a0, fail

  addi TESTNUM, s9, 7
  csrr a0, CSR_STIMECMP
  LREG a1, COL(C_FIN)(s3)
  bne a0, a1, fail
#if __riscv_xlen == 32
  addi TESTNUM, s9, 8
  csrr a0, CSR_STIMECMPH
  LREG a1, COL(C_FINH)(s3)
  bne a0, a1, fail
#endif

  addi s3, s3, ROW_WORDS * REGBYTES
  addi s9, s9, 16
  la t0, access_table_end
  bltu s3, t0, row_loop

  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH)
  j pass

  # ----------------------------------------------------------------------
  # Body: runs in the mode of the row.  a1/a2 only (the handler uses t0/t1).
  # ----------------------------------------------------------------------
access_body:
  addi TESTNUM, s9, 0
  PROBE(csrr a1, CSR_STIMECMP)
  LREG a2, COL(C_R)(s3)
  bne s8, a2, fail
  bgez a2, 3f                       # trapped: nothing read
  addi TESTNUM, s9, 1
  li a2, SENT_LO
  bne a1, a2, fail
3:
  addi TESTNUM, s9, 2
  li a1, W_LO
  PROBE(csrw CSR_STIMECMP, a1)
  LREG a2, COL(C_W)(s3)
  bne s8, a2, fail

  addi TESTNUM, s9, 3
  PROBE(csrr a1, CSR_STIMECMPH)
  LREG a2, COL(C_RH)(s3)
  bne s8, a2, fail
  bgez a2, 4f
  addi TESTNUM, s9, 4
  li a2, SENT_HI
  bne a1, a2, fail
4:
  addi TESTNUM, s9, 5
  li a1, W_HI
  PROBE(csrw CSR_STIMECMPH, a1)
  LREG a2, COL(C_WH)(s3)
  bne s8, a2, fail

  ecall
  j fail

  TEST_PASSFAIL

  SSTC_MTVEC_HANDLER

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA

  .align 3
  # STCE TM MPP     ecall                   stimecmp   stimecmph            stimecmp, stimecmph
  #                                         read write read     write       after the body
access_table:
  XWORD 0, 1, MODE_S, CAUSE_SUPERVISOR_ECALL, ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 0, 1, MODE_U, CAUSE_USER_ECALL,       ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 1, 0, MODE_S, CAUSE_SUPERVISOR_ECALL, ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 1, 0, MODE_U, CAUSE_USER_ECALL,       ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 0, 0, MODE_S, CAUSE_SUPERVISOR_ECALL, ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 0, 0, MODE_U, CAUSE_USER_ECALL,       ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
  XWORD 1, 1, MODE_S, CAUSE_SUPERVISOR_ECALL, OK,  OK,  HI(OK),  HI(OK),  W_LO,    W_HI
  XWORD 1, 1, MODE_U, CAUSE_USER_ECALL,       ILL, ILL, HI(ILL), HI(ILL), SENT_LO, SENT_HI
access_table_end:

RVTEST_DATA_END
