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
#   Access rules of stimecmp and vstimecmp with the hypervisor extension, from
#   HS-mode, U-mode, VS-mode and VU-mode.  Let hs_ok = menvcfg.STCE and
#   mcounteren.TM:
#     - HS-mode: stimecmp and vstimecmp are accessible when hs_ok, otherwise
#       an illegal instruction; henvcfg and hcounteren do not apply.
#     - U-mode: always an illegal instruction.
#     - VS-mode: without hs_ok, an illegal instruction.  With hs_ok,
#       stimecmp is vstimecmp, accessible when henvcfg.STCE and
#       hcounteren.TM are both 1, otherwise a virtual instruction; vstimecmp
#       itself (an H CSR) is always a virtual instruction.
#     - VU-mode: with hs_ok a virtual instruction (HS-mode could access the
#       CSR), otherwise an illegal instruction.
#     - stimecmph and vstimecmph do not exist on RV64: always an illegal
#       instruction, never a virtual instruction.
#   A read that does not trap returns the register it targets (from VS-mode,
#   stimecmp returns vstimecmp), a write that traps changes nothing, and a
#   write of stimecmp from VS-mode changes vstimecmp only.  henvcfg.STCE
#   reads 0 while menvcfg.STCE=0.
#
#   Six configurations x four modes, one row of access_table each.  The
#   configurations cover every rule once: all enables set, each one cleared
#   alone, and an M-level denial combined with H-level denials (illegal
#   instruction wins).  No exception is delegated: the M-mode handler records
#   the cause in s8, skips the access and returns to the mode under test.  The
#   ecall that ends the body gives the mode it ran in (cause and MPV).
#
#   TESTNUM = 16 * (row + 1) + check, the rows in table order:
#     check 0 read stimecmp: cause      1 read stimecmp: value
#           2 write stimecmp: cause     3 read vstimecmp: cause
#           4 read vstimecmp: value     5 write vstimecmp: cause
#           6 read stimecmph: cause     7 read vstimecmph: cause
#           8 cause of the closing ecall 9 mstatus.MPV of the closing ecall
#           10 stimecmp after the body  11 vstimecmp after the body
#           12 henvcfg.STCE read back before the body
#
#   Requires Sstc and RVH, on RV64.  Passes without running anything when
#   misa.H is 0 or on RV32.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"
#include "sstc.h"

#define SENT_S 0x3c3c00003c3c1111   // stimecmp before the body
#define SENT_V 0x3c3c00003c3c2222   // vstimecmp before the body
#define W_S    0x5a5a00005a5a5a01   // written to stimecmp by the body
#define W_V    0x5a5a00005a5a5a02   // written to vstimecmp by the body

#define OK NO_TRAP
#define M_HS 1, 0, CAUSE_SUPERVISOR_ECALL  // MPP, MPV, ecall cause
#define M_U  0, 0, CAUSE_USER_ECALL
#define M_VS 1, 1, CAUSE_VS_ECALL
#define M_VU 0, 1, CAUSE_USER_ECALL

// columns of a row
#define C_MSTCE 0
#define C_MTM   1
#define C_HSTCE 2
#define C_HTM   3
#define C_MPP   4
#define C_MPV   5
#define C_ECALL 6
#define C_SR    7
#define C_SRV   8
#define C_SW    9
#define C_VR    10
#define C_VRV   11
#define C_VW    12
#define C_SHR   13
#define C_VHR   14
#define C_FINS  15
#define C_FINV  16
#define ROW_WORDS 17
#define COL(c) c * REGBYTES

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
  csrw medeleg, zero
  csrw mideleg, zero
  csrw mie, zero
  csrw CSR_HEDELEG, zero
  csrw CSR_HIDELEG, zero
  csrw CSR_VSATP, zero
  csrw CSR_HGATP, zero

  la s3, access_table
  li s9, 16

row_loop:
  # menvcfg.STCE and mcounteren.TM, then henvcfg.STCE and hcounteren.TM
  MENVCFG_STCE_CLR
  LREG a0, COL(C_MSTCE)(s3)
  beqz a0, 1f
  MENVCFG_STCE_SET
1:
  csrci mcounteren, MCOUNTEREN_TM
  LREG a0, COL(C_MTM)(s3)
  beqz a0, 2f
  csrsi mcounteren, MCOUNTEREN_TM
2:
  HENVCFG_STCE_CLR
  LREG a0, COL(C_HSTCE)(s3)
  beqz a0, 3f
  HENVCFG_STCE_SET
3:
  csrci CSR_HCOUNTEREN, MCOUNTEREN_TM
  LREG a0, COL(C_HTM)(s3)
  beqz a0, 4f
  csrsi CSR_HCOUNTEREN, MCOUNTEREN_TM
4:
  # henvcfg.STCE is read-only zero while menvcfg.STCE=0
  addi TESTNUM, s9, 12
  HENVCFG_STCE_READ(a0)
  LREG a1, COL(C_MSTCE)(s3)
  LREG a2, COL(C_HSTCE)(s3)
  and a1, a1, a2
  bne a0, a1, fail

  li t0, SENT_S
  csrw CSR_STIMECMP, t0
  li t0, SENT_V
  csrw CSR_VSTIMECMP, t0

  LREG a0, COL(C_MPP)(s3)
  LREG a1, COL(C_MPV)(s3)
  ENTER_LOWER(a0, a1, access_body, access_done)

access_done:
  addi TESTNUM, s9, 8
  LREG a0, COL(C_ECALL)(s3)
  bne s10, a0, fail

  addi TESTNUM, s9, 9
  srli a0, s7, MSTATUS_MPV_BIT
  andi a0, a0, 1
  LREG a1, COL(C_MPV)(s3)
  bne a0, a1, fail

  addi TESTNUM, s9, 10
  csrr a0, CSR_STIMECMP
  LREG a1, COL(C_FINS)(s3)
  bne a0, a1, fail

  addi TESTNUM, s9, 11
  csrr a0, CSR_VSTIMECMP
  LREG a1, COL(C_FINV)(s3)
  bne a0, a1, fail

  addi s3, s3, ROW_WORDS * REGBYTES
  addi s9, s9, 16
  la t0, access_table_end
  bltu s3, t0, row_loop

  # leave the timers quiet
  li t0, -1
  csrw CSR_STIMECMP, t0
  csrw CSR_VSTIMECMP, t0
  j pass

  # ----------------------------------------------------------------------
  # Body: runs in the mode of the row.  a1/a2 only (the handler uses t0/t1).
  # ----------------------------------------------------------------------
access_body:
  addi TESTNUM, s9, 0
  PROBE(csrr a1, CSR_STIMECMP)
  LREG a2, COL(C_SR)(s3)
  bne s8, a2, fail
  bgez a2, 5f                       # trapped: nothing read
  addi TESTNUM, s9, 1
  LREG a2, COL(C_SRV)(s3)
  bne a1, a2, fail
5:
  addi TESTNUM, s9, 2
  li a1, W_S
  PROBE(csrw CSR_STIMECMP, a1)
  LREG a2, COL(C_SW)(s3)
  bne s8, a2, fail

  addi TESTNUM, s9, 3
  PROBE(csrr a1, CSR_VSTIMECMP)
  LREG a2, COL(C_VR)(s3)
  bne s8, a2, fail
  bgez a2, 6f
  addi TESTNUM, s9, 4
  LREG a2, COL(C_VRV)(s3)
  bne a1, a2, fail
6:
  addi TESTNUM, s9, 5
  li a1, W_V
  PROBE(csrw CSR_VSTIMECMP, a1)
  LREG a2, COL(C_VW)(s3)
  bne s8, a2, fail

  addi TESTNUM, s9, 6
  PROBE(csrr a1, CSR_STIMECMPH)
  LREG a2, COL(C_SHR)(s3)
  bne s8, a2, fail

  addi TESTNUM, s9, 7
  PROBE(csrr a1, CSR_VSTIMECMPH)
  LREG a2, COL(C_VHR)(s3)
  bne s8, a2, fail

  ecall
  j fail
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

#if __riscv_xlen == 64
  .align 3
  # menvcfg.STCE mcounteren.TM henvcfg.STCE hcounteren.TM, mode,
  #   stimecmp read (cause, value), write; vstimecmp read (cause, value),
  #   write; stimecmph read; vstimecmph read; stimecmp, vstimecmp after
access_table:
  # all enables set
  .dword 1,1,1,1, M_HS, OK,  SENT_S, OK,  OK,   SENT_V, OK,   ILL, ILL, W_S,    W_V     # 1111 HS
  .dword 1,1,1,1, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1111 U
  .dword 1,1,1,1, M_VS, OK,  SENT_V, OK,  VIRT, 0,      VIRT, ILL, ILL, SENT_S, W_S     # 1111 VS
  .dword 1,1,1,1, M_VU, VIRT,0,      VIRT,VIRT, 0,      VIRT, ILL, ILL, SENT_S, SENT_V  # 1111 VU
  # menvcfg.STCE=0: illegal instruction everywhere below M-mode
  .dword 0,1,1,1, M_HS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 0111 HS
  .dword 0,1,1,1, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 0111 U
  .dword 0,1,1,1, M_VS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 0111 VS
  .dword 0,1,1,1, M_VU, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 0111 VU
  # mcounteren.TM=0: illegal instruction everywhere below M-mode
  .dword 1,0,1,1, M_HS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1011 HS
  .dword 1,0,1,1, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1011 U
  .dword 1,0,1,1, M_VS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1011 VS
  .dword 1,0,1,1, M_VU, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1011 VU
  # henvcfg.STCE=0: HS-mode unaffected, VS-mode stimecmp is virtual
  .dword 1,1,0,1, M_HS, OK,  SENT_S, OK,  OK,   SENT_V, OK,   ILL, ILL, W_S,    W_V     # 1101 HS
  .dword 1,1,0,1, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1101 U
  .dword 1,1,0,1, M_VS, VIRT,0,      VIRT,VIRT, 0,      VIRT, ILL, ILL, SENT_S, SENT_V  # 1101 VS
  .dword 1,1,0,1, M_VU, VIRT,0,      VIRT,VIRT, 0,      VIRT, ILL, ILL, SENT_S, SENT_V  # 1101 VU
  # hcounteren.TM=0: same as henvcfg.STCE=0
  .dword 1,1,1,0, M_HS, OK,  SENT_S, OK,  OK,   SENT_V, OK,   ILL, ILL, W_S,    W_V     # 1110 HS
  .dword 1,1,1,0, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1110 U
  .dword 1,1,1,0, M_VS, VIRT,0,      VIRT,VIRT, 0,      VIRT, ILL, ILL, SENT_S, SENT_V  # 1110 VS
  .dword 1,1,1,0, M_VU, VIRT,0,      VIRT,VIRT, 0,      VIRT, ILL, ILL, SENT_S, SENT_V  # 1110 VU
  # mcounteren.TM=0 with henvcfg.STCE=0 and hcounteren.TM=0: illegal wins
  .dword 1,0,0,0, M_HS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1000 HS
  .dword 1,0,0,0, M_U, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1000 U
  .dword 1,0,0,0, M_VS, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1000 VS
  .dword 1,0,0,0, M_VU, ILL, 0,      ILL, ILL,  0,      ILL,  ILL, ILL, SENT_S, SENT_V  # 1000 VU
access_table_end:
#endif

RVTEST_DATA_END
