# See LICENSE for license details.

#*****************************************************************************
# hfence_gvma_napot.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3775.
#
# HFENCE.GVMA with an address must invalidate a G-stage 64 KiB NAPOT
# translation for any guest physical page of its range, not only for the
# first page.
#
# VS-stage bare (vsatp = 0), so the G stage alone translates HLV accesses.
# GPA_N .. GPA_N + 0xffff is one G-stage NAPOT leaf to napot_region.
#
#   probe 1 : hlv.d GPA_N + 0x8000 reads VALUE_A, the NAPOT translation
#             enters the TLB
#   probe 2 : the 16 PTEs become 4 KiB leaves and page 8 now maps to
#             page_b; hfence.gvma (GPA_N + 0x8000) >> 2, x0; hlv.d
#             GPA_N + 0x8000 must read VALUE_B
#   probe 3, 4 : the same with rs2 = the VMID of hgatp, if VMID is writable
#
# tohost = 2 * TESTNUM + 1 on a wrong value or an unexpected trap.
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
#define HGATP_VMID_SHIFT  44
#define HSTATUS_SPVP      (1 << 8)

#define GPA_N        0x0040000000
#define VALUE_A      0x00000000aaaaaaaa
#define VALUE_B      0x00000000bbbbbbbb

#define G_LEAF     (PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D)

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

  li   t0, VALUE_A
  la   t1, napot_region
  li   t2, 0x8000
  add  t1, t1, t2
  sd   t0, 0(t1)
  li   t0, VALUE_B
  la   t1, page_b
  sd   t0, 0(t1)

  # ---- G-stage: root[1] -> g_l1[0] -> g_l0[0..15]
  PTE_PTR g_l1
  la   t2, g_root
  sd   t0, (((GPA_N >> 30) & 0x7ff) * 8)(t2)
  PTE_PTR g_l0
  la   t2, g_l1
  sd   t0, 0(t2)

  li   t0, HSTATUS_SPVP              /* HLV runs at effective privilege S */
  csrw CSR_HSTATUS, t0
  csrw CSR_VSSTATUS, zero
  csrw CSR_VSATP, zero

  # ---- hgatp = Sv39x4, VMID 0
  la   s2, g_root
  srli s2, s2, 12
  li   t1, HGATP_MODE_SV39X4
  slli t1, t1, 60
  or   s2, s2, t1
  csrw CSR_HGATP, s2

  li   TESTNUM, 1
  li   s3, 0                         /* rs2 of hfence.gvma */
  jal  ra, napot_then_fence

  # ---- the same with VMID 1 and rs2 = VMID
  li   t1, 1
  slli t1, t1, HGATP_VMID_SHIFT
  or   t1, s2, t1
  csrw CSR_HGATP, t1
  csrr t1, CSR_HGATP
  srli s3, t1, HGATP_VMID_SHIFT
  andi s3, s3, 1
  beqz s3, pass                      /* VMID not writable */
  li   TESTNUM, 3
  jal  ra, napot_then_fence
  j    pass

# TESTNUM, TESTNUM + 1: map the NAPOT leaf, read page 8, remap page 8 to
# page_b, hfence.gvma page 8 with rs2 = s3, read page 8 again.
napot_then_fence:
  la   t2, g_l0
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
  hfence.gvma
  hfence.vvma

  li   a0, GPA_N + 0x8000
  hlv.d t1, (a0)
  li   t0, VALUE_A
  bne  t1, t0, fail

  # 4 KiB leaves to the same pages, page 8 to page_b
  addi TESTNUM, TESTNUM, 1
  la   t2, g_l0
  la   t0, napot_region
  srli t0, t0, 12
  slli t0, t0, 10
  li   t1, G_LEAF
  or   t0, t0, t1
  li   t3, 16
  li   t4, (1 << 10)
1:
  sd   t0, 0(t2)
  add  t0, t0, t4
  addi t2, t2, 8
  addi t3, t3, -1
  bnez t3, 1b
  PTE_PTR page_b
  li   t1, G_LEAF
  or   t0, t0, t1
  la   t2, g_l0
  sd   t0, (8 * 8)(t2)
  fence

  srli t0, a0, 2
  hfence.gvma t0, s3
  hlv.d t1, (a0)
  li   t0, VALUE_B
  bne  t1, t0, fail
  ret

  TEST_PASSFAIL

  .align 2
  .global mtvec_handler
mtvec_handler:
  csrr t5, mcause
  mv   TESTNUM, t5                   /* any trap: report its cause */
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
page_b:  .fill 512, 8, 0
RVTEST_DATA_END
