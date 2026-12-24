# See LICENSE for license details.

#*****************************************************************************
# g_napot_subpages_sv39x4.S
#-----------------------------------------------------------------------------
#
# Regression test for issue #3569: a G-stage NAPOT leaf (64 KiB) must translate
# each of its 16 guest-physical subpages to the correct physical page, whether
# cached in the L1 TLB (cva6_tlb.sv) or the shared L2 TLB (cva6_shared_tlb.sv).
#
# The test initializes G-stage translation only (vsatp=Bare, hgatp=Sv39x4).
#
# Round 1 reads `test_data` right after setup, still L1-resident. Round 2
# reads it again after evicting L1 with unrelated accesses, hitting L2 on
# targets with CVA6Cfg.UseSharedTlb == 1 (elsewhere, just a redundant re-walk
# via the PTW).
#
# tohost = 3 on any failure (a wrong value in either round, or an
# unexpected trap); TESTNUM stays fixed at 1 throughout.
#

#include "riscv_test.h"
#include "test_macros.h"

#define HGATP_MODE_SV39X4 8
#define IDENTITY_REGION 0x80000000  /* root index 2 */
#define TEST_GPA_REGION 0x40000000  /* root index 1 */
#define DUMMY_EVICTION_OFFSET 0x20000  /* 32 pages: half of SharedTlbDepth (64) */
#define G_LEAF_FLAGS (PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D)
#define G_NAPOT_64K_FLAGS ((1 << 63) | (0x8 << PTE_PPN_SHIFT) | G_LEAF_FLAGS)

# Builds a non-leaf PTE pointing at \sym (written to t0)
.macro MAKE_PTE_PTR sym
  la   t0, \sym
  srli t0, t0, 12
  slli t0, t0, PTE_PPN_SHIFT
  ori  t0, t0, PTE_V
.endm

# Computes t2 = &g_l0[VPN0] from the GPA in \gpa_reg
.macro GPA_TO_L0_SLOT gpa_reg
  srli t1, \gpa_reg, 12
  andi t1, t1, 0x1ff
  slli t1, t1, 3
  la   t2, g_l0
  add  t2, t2, t1
.endm

# Writes the PTE leaf in t0 into \count consecutive g_l0 slots starting at t2
.macro WRITE_PTE_TO_MULTIPLE_SLOTS count
  li   t3, \count
1:
  sd   t0, 0(t2)
  addi t2, t2, 8
  addi t3, t3, -1
  bnez t3, 1b
.endm

RVTEST_RV64M
RVTEST_CODE_BEGIN

  # Initialize the G-stage root table's entry `2` as identity leaf (mapped @ 0x80000000)
  la   t0, g_root
  li   t1, ((IDENTITY_REGION >> 12) << PTE_PPN_SHIFT) | G_LEAF_FLAGS
  sd   t1, (2*8)(t0)

  # Construct root/l1 non-leaf PTEs for TEST_GPA_REGION
  li   s0, TEST_GPA_REGION
  srli t1, s0, 30
  slli t1, t1, 3
  la   t2, g_root
  add  t2, t2, t1
  MAKE_PTE_PTR g_l1
  sd   t0, 0(t2)
  srli t1, s0, 21
  andi t1, t1, 0x1ff
  slli t1, t1, 3
  la   t2, g_l1
  add  t2, t2, t1
  MAKE_PTE_PTR g_l0
  sd   t0, 0(t2)

  # Construct (NAPOT) PTE leaf for TEST_GPA_REGION
  GPA_TO_L0_SLOT s0
  la   t0, test_data
  srli t0, t0, 12
  slli t0, t0, PTE_PPN_SHIFT
  li   t1, G_NAPOT_64K_FLAGS
  or   t0, t0, t1
  WRITE_PTE_TO_MULTIPLE_SLOTS 16

  # Construct (non-NAPOT) PTE leaves for `dummy_eviction_page` region (all point to the same PA)
  li   t0, DUMMY_EVICTION_OFFSET
  add  s1, s0, t0                    /* s1 = DUMMY_EVICTION_GPA, kept for guest code */
  GPA_TO_L0_SLOT s1
  la   t0, dummy_eviction_page
  srli t0, t0, 12
  slli t0, t0, PTE_PPN_SHIFT
  ori  t0, t0, G_LEAF_FLAGS
  WRITE_PTE_TO_MULTIPLE_SLOTS 16

  # Activate G-stage translation
  la   t0, g_root
  srli t0, t0, 12
  li   t1, HGATP_MODE_SV39X4
  slli t1, t1, 60
  or   t0, t0, t1
  csrw CSR_HGATP, t0                 # hgatp = Sv39x4 | root
  csrw CSR_VSATP, zero               # vsatp = Bare
  csrw CSR_HEDELEG, zero             # nothing delegated: all traps to M
  csrw medeleg, zero

  # Enter VS-mode: MPP=S, MPV=1
  li   t0, MSTATUS_MPP
  csrc mstatus, t0
  li   t0, (PRV_S << 11)             # MPP = S
  csrs mstatus, t0
  li   t0, 1
  slli t0, t0, 39                    # mstatus.MPV
  csrs mstatus, t0

  la   t0, guest_code
  csrw mepc, t0
  mret                               # switch to VS-mode

guest_code:
  li   TESTNUM, 1
  # Round 1: initial read of `test_data` (all 16 target PTEs should be fresh, resident in L1)
  mv   a0, s0                        /* a0 = TEST_GPA_REGION */
  li   a1, 0
  li   t2, 0x1000
  li   t3, 16
1:
  ld   t1, 0(a0)
  bne  t1, a1, fail
  add  a0, a0, t2
  addi a1, a1, 1
  bltu a1, t3, 1b

  # Read `dummy_eviction_page` to evict `test_data` pages from L1 (assuming L1 size is 16
  # entries)
  mv   a0, s1                        /* a0 = DUMMY_EVICTION_GPA */
  li   t3, 16
2:
  ld   t1, 0(a0)
  add  a0, a0, t2
  addi t3, t3, -1
  bnez t3, 2b

  # Round 2: TLB entries should be gone from L1; and should now be served from L2 on targets
  # with CVA6Cfg.UseSharedTlb == 1 (otherwise this just re-walks via the PTW)
  mv   a0, s0
  li   a1, 0
  li   t3, 16
3:
  ld   t1, 0(a0)
  bne  t1, a1, fail
  add  a0, a0, t2
  addi a1, a1, 1
  bltu a1, t3, 3b
  j    pass

  TEST_PASSFAIL

  .align 2
  .global mtvec_handler
mtvec_handler:
  j    fail                          # any trap is unexpected

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA

.p2align 16
# The physical memory TEST_GPA_REGION's NAPOT leaf translates to. Used to confirm each
# subpage resolves to the correct physical page. The pattern is as follows:
#
#   test_data + 0x0000: 0
#   test_data + 0x1000: 1
#   ...
#   test_data + 0xf000: 15
#
test_data:
.set idx, 0
.rept 16
  .dword idx
  .fill 4088, 1, 0
  .set idx, idx + 1
.endr

.p2align 12
# The physical memory for DUMMY_EVICTION_GPA's 16 non-NAPOT leaves. It is used as
# sample data to be read (and discarded) in order to evict current L1 cache entries.
dummy_eviction_page:  .fill 512, 8, 0

.align 14
# The G-stage root table
g_root:  .fill 2048, 8, 0

.p2align 12
# The G-stage level-1 table
g_l1:    .fill 512, 8, 0

.p2align 12
# The G-stage level-0 table
g_l0:    .fill 512, 8, 0
RVTEST_DATA_END
