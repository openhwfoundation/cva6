# See LICENSE for license details.

#*****************************************************************************
# instr-guest-page-fault-port1-rv64.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3776.
#
# With RVH=1 and SuperscalarEn=1, an instruction guest-page fault must be
# reported with mcause = 20 and mtval2 = GPA >> 2 also when the faulting
# fetch entry leaves the instruction queue on the second issue port.
#
# vsatp = Bare and hgatp = Sv39x4. Each guest code page is followed by a
# page with no G-stage mapping. VS-mode code runs dependent divisions,
# then a run of nops that falls through into the unmapped page. While the
# divisions stall issue, the frontend reaches the unmapped page, so the
# last nop and the faulting entry can leave the queue in the same cycle.
# The test repeats this for several nop counts and entry points, so that
# the faulting entry lands on each port.
#

#include "riscv_test.h"
#include "test_macros.h"

.option arch, +h
.option norvc

#define CSR_HGATP   0x680
#define CSR_VSATP   0x280
#define CSR_HEDELEG 0x602
#define CSR_MTVAL2  0x34b

#define HGATP_MODE_SV39X4 8
#define CAUSE_INSTR_GUEST_PAGE_FAULT 20

#define NB_PAIRS 8
#define NB_ENTRIES 4

# Guest block: entry nops, padding nops, divisions, tail nops (see guest_pair)
#define GUEST_BLOCK_SIZE (4 * (NB_ENTRIES + 16 + 6))

#define PTE_LEAF (PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D)

RVTEST_RV64M
RVTEST_CODE_BEGIN

  # G stage: root[2] -> l1, l1[GPA[29:21]] -> l0, a 4 KiB identity leaf
  # for each guest code page, nothing for the page after it.
  la   t0, guest_pages
  srli t1, t0, 21
  andi t1, t1, 0x1ff
  slli t1, t1, 3
  la   t2, g_l1
  add  t1, t1, t2
  la   t3, g_l0
  srli t3, t3, 12
  slli t3, t3, 10
  ori  t3, t3, PTE_V
  sd   t3, 0(t1)

  srli t2, t2, 12
  slli t2, t2, 10
  ori  t2, t2, PTE_V
  la   t1, g_root
  sd   t2, (2 * 8)(t1)

  la   t1, g_l0
  li   t2, NB_PAIRS
1:
  srli t3, t0, 12
  andi t4, t3, 0x1ff
  slli t4, t4, 3
  add  t4, t4, t1
  slli t3, t3, 10
  ori  t3, t3, PTE_LEAF
  sd   t3, 0(t4)
  li   t3, 0x2000
  add  t0, t0, t3
  addi t2, t2, -1
  bnez t2, 1b

  la   t0, g_root
  srli t0, t0, 12
  li   t1, HGATP_MODE_SV39X4
  slli t1, t1, 60
  or   t0, t0, t1
  csrw CSR_HGATP, t0
  csrw CSR_VSATP, zero
  csrw CSR_HEDELEG, zero
  csrw medeleg, zero
  hfence.gvma

  # s0: guest page, s1: entry point index, s2: pair counter
  la   s0, guest_pages
  li   s1, 0
  li   s2, 0
  li   TESTNUM, 2

enter_guest:
  # mret to VS-mode: MPP = S, MPV = 1
  li   t0, MSTATUS_MPP
  csrc mstatus, t0
  li   t0, (1 << 11)
  csrs mstatus, t0
  li   t0, 1
  slli t0, t0, 39
  csrs mstatus, t0
  # entry point: guest_block start + 4 * s1
  li   t0, 0x1000 - GUEST_BLOCK_SIZE
  add  t0, t0, s0
  slli t1, s1, 2
  add  t0, t0, t1
  csrw mepc, t0
  mret

  .p2align 8
  .global mtvec_handler
mtvec_handler:
  csrr t5, mcause
  li   t6, CAUSE_INSTR_GUEST_PAGE_FAULT
  bne  t5, t6, fail
  # mtval2: guest physical address of the unmapped page, shifted right by 2
  csrr t5, CSR_MTVAL2
  li   t6, 0x1000
  add  t6, t6, s0
  srli t6, t6, 2
  bne  t5, t6, fail

  addi TESTNUM, TESTNUM, 1
  addi s1, s1, 1
  li   t0, NB_ENTRIES
  bltu s1, t0, enter_guest
  li   s1, 0
  li   t0, 0x2000
  add  s0, s0, t0
  addi s2, s2, 1
  li   t0, NB_PAIRS
  bltu s2, t0, enter_guest

  j    pass

  TEST_PASSFAIL

# Guest code: entry nops, padding nops, four dependent long divisions,
# then \tail nops that end on the page boundary. The next page has no
# G-stage mapping.
.macro guest_pair tail
  .p2align 12
  .fill (0x1000 - GUEST_BLOCK_SIZE) / 4, 4, 0x00000013
  .rept NB_ENTRIES
  nop
  .endr
  .rept 16 - \tail
  nop
  .endr
  li   t1, -1
  li   t2, 1
  divu t1, t1, t2
  divu t1, t1, t2
  divu t1, t1, t2
  divu t1, t1, t2
  .rept \tail
  nop
  .endr
  .fill 0x1000 / 4, 4, 0x00000013
.endm

  .p2align 12
guest_pages:
  guest_pair 9
  guest_pair 10
  guest_pair 11
  guest_pair 12
  guest_pair 13
  guest_pair 14
  guest_pair 15
  guest_pair 16

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA

.p2align 14
g_root:
  .fill 2048, 8, 0
g_l1:
  .fill 512, 8, 0
g_l0:
  .fill 512, 8, 0

RVTEST_DATA_END
