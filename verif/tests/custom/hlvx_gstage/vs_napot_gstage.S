# See LICENSE for license details.

#*****************************************************************************
# vs_napot_gstage.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3727.
#
# A VS-stage 64 KiB NAPOT leaf maps GVA[15:12] to GPA[15:12] unchanged
# (Svnapot: the implicit read of the PTE replaces PPN[3:0] with VPN[3:0]).
# The G stage must then translate that guest physical address, not the one
# built from the encoded PPN[3:0] = 1000.
#
# VS stage (vsatp Sv39): GVA_N .. GVA_N + 0xffff is one NAPOT leaf to
# GPA_REGION. G stage (hgatp Sv39x4): GPA 0x8000_0000 is a 1 GiB identity
# leaf (code, data, VS page tables); GPA_REGION maps to napot_region,
#   round 1 : through 16 4 KiB leaves
#   round 2 : through one 1 GiB leaf
# Page i of napot_region holds i. hlv.d GVA_N + i * 0x1000 must read i.
#
# tohost = 2 * TESTNUM + 1 on a wrong value (TESTNUM = 16 * round + i + 1)
# or on an unexpected trap (TESTNUM = mcause).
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

  # page i of napot_region holds i
  la   t1, napot_region
  li   t0, 0
  li   t2, 0x1000
  li   t3, 16
1:
  sd   t0, 0(t1)
  add  t1, t1, t2
  addi t0, t0, 1
  bltu t0, t3, 1b

  # ---- G stage: root[2] = 1 GiB identity leaf for 0x8000_0000
  li   t0, ((0x80000000 >> 12) << 10) | G_LEAF
  la   t2, g_root
  sd   t0, (2 * 8)(t2)

  # round 1: root[GPA_REGION[40:30]] -> g_l1 -> g_l0, 16 4 KiB leaves
  la   s0, napot_region
  li   t0, GPA_OFFSET
  sub  s0, s0, t0                    /* s0 = GPA_REGION */
  srli t1, s0, 30
  slli t1, t1, 3
  la   t2, g_root
  add  s1, t2, t1                    /* s1 = &root[GPA_REGION[40:30]] */
  PTE_PTR g_l1
  sd   t0, 0(s1)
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

  # ---- VS stage: vs_root[GVA_N[38:30]] -> vs_l1[0] -> vs_l0[0..15]
  PTE_PTR vs_l1
  la   t2, vs_root
  sd   t0, (((GVA_N >> 30) & 0x1ff) * 8)(t2)
  PTE_PTR vs_l0
  la   t2, vs_l1
  sd   t0, 0(t2)
  srli t0, s0, 12
  ori  t0, t0, 0x8                   /* PPN[3:0] = 1000: 64 KiB range */
  slli t0, t0, 10
  ori  t0, t0, VS_LEAF
  li   t1, 1
  slli t1, t1, 63                    /* N */
  or   t0, t0, t1
  la   t2, vs_l0
  li   t3, 16
1:
  sd   t0, 0(t2)
  addi t2, t2, 8
  addi t3, t3, -1
  bnez t3, 1b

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

  li   TESTNUM, 1
  jal  ra, read_pages

  # round 2: GPA_REGION through a 1 GiB G-stage leaf (PA = GPA + GPA_OFFSET)
  li   t0, ((0x80000000 >> 12) << 10) | G_LEAF
  sd   t0, 0(s1)
  hfence.gvma
  hfence.vvma
  li   TESTNUM, 17
  jal  ra, read_pages
  j    pass

# hlv.d GVA_N + i * 0x1000 must read i, TESTNUM incremented per page
read_pages:
  li   a0, GVA_N
  li   a1, 0
  li   t2, 0x1000
  li   t3, 16
1:
  hlv.d t1, (a0)
  bne  t1, a1, fail
  addi TESTNUM, TESTNUM, 1
  add  a0, a0, t2
  addi a1, a1, 1
  bltu a1, t3, 1b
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
vs_root: .fill 512, 8, 0
.p2align 12
vs_l1:   .fill 512, 8, 0
.p2align 12
vs_l0:   .fill 512, 8, 0
RVTEST_DATA_END
