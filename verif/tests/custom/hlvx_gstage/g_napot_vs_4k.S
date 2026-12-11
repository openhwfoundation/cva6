# See LICENSE for license details.

#*****************************************************************************
# g_napot_vs_4k.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3823.
#
# Under two-stage translation, a G-stage 64 KiB NAPOT leaf covers a range of
# guest physical addresses, not of guest virtual addresses. A VS-stage 4 KiB
# leaf through such a G-stage leaf translates only its own 4 KiB page, so
# a GVA in the same 64 KiB range whose VS-stage PTE is invalid must still
# raise a load page fault.
#
# VS stage (vsatp Sv39): GVA_N is a 4 KiB leaf to GPA_REGION, GVA_N + 0x2000
# has no valid PTE. G stage (hgatp Sv39x4): GPA 0x8000_0000 is a 1 GiB
# identity leaf (code, data, VS page tables), GPA_REGION .. + 0xffff is a
# 64 KiB NAPOT leaf to napot_region.
#
#   1. hlv.d GVA_N reads 0 (page 0 of napot_region).
#   2. hlv.d GVA_N + 0x2000 raises a load page fault (mcause 13). mtval is
#      not checked: base_rv64_h_svnapot also runs on targets without TvalEn.
#
# tohost = 2 * TESTNUM + 1 on failure; on an unexpected trap TESTNUM = mcause.
#
#include "riscv_test.h"
#include "test_macros.h"
.option arch, +h
#define CSR_HSTATUS  0x600
#define CSR_VSSTATUS 0x200
#define CSR_VSATP    0x280
#define CSR_HEDELEG  0x602
#define CSR_HGATP    0x680
#define HGATP_MODE_SV39X4 8
#define SATP_MODE_SV39    8
#define HSTATUS_SPVP      (1 << 8)
#define GVA_N        0x0040000000
/* GPA_REGION = napot_region - GPA_OFFSET: GPA 0x4000_0000 + x is PA 0x8000_0000 + x */
#define GPA_OFFSET   0x0040000000
#define G_LEAF     (PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D)
#define VS_LEAF    (PTE_V | PTE_R | PTE_W | PTE_A | PTE_D)
/* t0 = non-leaf PTE pointing at \sym. */
.macro PTE_PTR sym
  la   t0, \sym
  srli t0, t0, 12
  slli t0, t0, 10
  ori  t0, t0, PTE_V
.endm
RVTEST_RV64M
RVTEST_CODE_BEGIN
  csrw CSR_HEDELEG, zero
  csrw medeleg, zero
  li   a5, 0                         /* 1: a load page fault is expected */
  # ---- G stage: root[2] = 1 GiB identity leaf for 0x8000_0000
  li   t0, ((0x80000000 >> 12) << 10) | G_LEAF
  la   t2, g_root
  sd   t0, (2 * 8)(t2)
  # root[GPA_REGION[40:30]] -> g_l1 -> g_l0, 16 copies of one NAPOT leaf
  la   s0, napot_region
  li   t0, GPA_OFFSET
  sub  s0, s0, t0                    /* s0 = GPA_REGION */
  srli t1, s0, 30
  slli t1, t1, 3
  la   t2, g_root
  add  t2, t2, t1
  PTE_PTR g_l1
  sd   t0, 0(t2)
  srli t1, s0, 21
  andi t1, t1, 0x1ff
  slli t1, t1, 3
  la   t2, g_l1
  add  t2, t2, t1
  PTE_PTR g_l0
  sd   t0, 0(t2)
  srli t1, s0, 12
  andi t1, t1, 0x1ff
  slli t1, t1, 3
  la   t2, g_l0
  add  t2, t2, t1
  la   t0, napot_region
  srli t0, t0, 12
  ori  t0, t0, 0x8                   /* PPN[3:0] = 1000: 64 KiB range */
  slli t0, t0, 10
  li   t1, G_LEAF
  or   t0, t0, t1
  li   t1, 1
  slli t1, t1, 63                    /* N */
  or   t0, t0, t1
  li   t3, 16
1:
  sd   t0, 0(t2)
  addi t2, t2, 8
  addi t3, t3, -1
  bnez t3, 1b
  # ---- VS stage: vs_root[GVA_N[38:30]] -> vs_l1[0] -> vs_l0[0] only
  PTE_PTR vs_l1
  la   t2, vs_root
  sd   t0, (((GVA_N >> 30) & 0x1ff) * 8)(t2)
  PTE_PTR vs_l0
  la   t2, vs_l1
  sd   t0, 0(t2)
  srli t0, s0, 12
  slli t0, t0, 10
  ori  t0, t0, VS_LEAF
  la   t2, vs_l0
  sd   t0, 0(t2)
  # ---- translation on
  li   t0, HSTATUS_SPVP              /* HLV runs at effective privilege S */
  csrw CSR_HSTATUS, t0
  csrw CSR_VSSTATUS, zero
  la   t0, vs_root
  srli t0, t0, 12
  li   t1, SATP_MODE_SV39
  slli t1, t1, 60
  or   t0, t0, t1
  csrw CSR_VSATP, t0
  la   t0, g_root
  srli t0, t0, 12
  li   t1, HGATP_MODE_SV39X4
  slli t1, t1, 60
  or   t0, t0, t1
  csrw CSR_HGATP, t0
  hfence.gvma
  hfence.vvma
  # 1. page 0 is mapped
  li   TESTNUM, 1
  li   a0, GVA_N
  li   t1, -1
  hlv.d t1, (a0)
  bnez t1, fail
  # 2. page 2 has no VS-stage leaf
  li   TESTNUM, 2
  li   a0, GVA_N + 0x2000
  li   a5, 1
  hlv.d t1, (a0)
  li   TESTNUM, 3
  li   t0, 2
  bne  a5, t0, fail                  /* no load page fault */
  j    pass
  TEST_PASSFAIL
  .align 2
  .global mtvec_handler
mtvec_handler:
  csrr t5, mcause
  li   t6, 1
  bne  a5, t6, 2f
  li   t6, 13
  bne  t5, t6, 2f
  li   a5, 2
  csrr t6, mepc
  addi t6, t6, 4
  csrw mepc, t6
  mret
2:
  mv   TESTNUM, t5                   /* unexpected trap: report its cause */
  j    fail
RVTEST_CODE_END
  .data
RVTEST_DATA_BEGIN
  TEST_DATA
.p2align 16
napot_region: .fill 8192, 8, 0      /* 64 KiB */
.p2align 14
g_root:  .fill 2048, 8, 0            /* 16 KiB Sv39x4 root */
.p2align 12
g_l1:    .fill 512, 8, 0
.p2align 12
g_l0:    .fill 512, 8, 0
.p2align 12
vs_root: .fill 512, 8, 0
.p2align 12
vs_l1:   .fill 512, 8, 0
.p2align 12
vs_l0:   .fill 512, 8, 0
RVTEST_DATA_END
