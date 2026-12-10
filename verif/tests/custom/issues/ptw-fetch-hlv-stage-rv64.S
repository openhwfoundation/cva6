# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   ptw-fetch-hlv-stage-rv64.S
#
#   Issue #3475. In HS-mode (V=0) with satp = Sv39, an instruction fetch page
#   walk must be a single S-stage walk of satp, even when an HLV in flight
#   needs a two-stage walk (hgatp = Sv39x4, vsatp = Bare). Each iteration
#   executes sfence.vma, then an HLV and nops, so that the HLV data walk and
#   the fetch walk of the following instructions overlap.
#   Fetch uses satp: the code gigapage is mapped. HLV uses hgatp: GPA 0 maps
#   to the gigapage of the code, and the code gigapage is not mapped by hgatp.
#   A fetch walk done with the HLV stage (hgatp) takes an instruction page
#   fault or guest page fault, which reaches the default M-mode handler.
# ------------------------------------------------------------------------------

#include "riscv_test.h"
#include "test_macros.h"

.option arch, +h

#define CSR_HSTATUS  0x600
#define CSR_HEDELEG  0x602
#define CSR_HGATP    0x680
#define CSR_VSATP    0x280
#define HSTATUS_SPVP (1 << 8)
#define GIGA_MASK    0x3fffffff
#define LEAF_G (PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D)
#define LEAF_S (PTE_V | PTE_R | PTE_W | PTE_X | PTE_A | PTE_D)

.macro ITER nops
  sfence.vma
  hlv.d t1, (a0)
  .rept \nops
  nop
  .endr
  bne  t1, a1, fail
.endm

RVTEST_RV64M
RVTEST_CODE_BEGIN

  csrw CSR_HEDELEG, zero
  csrw medeleg, zero

  # G-stage: root[0] -> gigapage of the code (identity offset).
  li   t0, (DRAM_BASE >> 12) << 10
  ori  t0, t0, LEAF_G
  la   t2, g_root
  sd   t0, 0(t2)
  srli t0, t2, 12
  li   t1, 8
  slli t1, t1, 60
  or   t0, t0, t1
  csrw CSR_HGATP, t0
  csrw CSR_VSATP, zero

  # S-stage: gigapage of the code, identity.
  li   t0, (DRAM_BASE >> 12) << 10
  ori  t0, t0, LEAF_S
  la   t2, s_root
  li   t3, ((DRAM_BASE >> 30) & 0x1ff)
  slli t3, t3, 3
  add  t2, t2, t3
  sd   t0, 0(t2)
  la   t2, s_root
  srli t0, t2, 12
  li   t1, SATP_MODE_SV39
  slli t1, t1, 60
  or   t0, t0, t1
  csrw satp, t0

  li   t0, HSTATUS_SPVP
  csrw CSR_HSTATUS, t0
  li   t0, MSTATUS_MPP
  csrc mstatus, t0
  li   t0, (1 << 11)
  csrs mstatus, t0
  la   t0, hs_entry
  csrw mepc, t0
  mret

hs_entry:
  la   a0, data
  li   t0, GIGA_MASK
  and  a0, a0, t0
  li   a1, 0x1122334455667788
  la   t0, data
  sd   a1, 0(t0)
  sfence.vma
  hfence.gvma
  hfence.vvma
  li   TESTNUM, 1
  .rept 8
  ITER 0
  ITER 1
  ITER 2
  ITER 3
  ITER 5
  .endr
  j    pass

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
.align 12
s_root: .fill 512, 8, 0
.align 14
g_root: .fill 2048, 8, 0
.align 3
data:   .dword 0
RVTEST_DATA_END
