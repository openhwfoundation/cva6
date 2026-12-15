# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#=======================================================================
#      Load from an execute-only page with a cached translation, Sv39
#-----------------------------------------------------------------------
# With mstatus.MXR = 0, loads from pages whose leaf PTE has R = 0 and
# X = 1 raise LOAD_PAGE_FAULT (13) with mtval set to the load address.
# This holds even when the translation is already cached: fetching from
# the page does not make it readable. Clearing MXR also takes effect
# without sfence.vma.
#
# Two 4 KiB pages are mapped X = 1, R = 0, W = 0. The code runs in S-mode
# from a 1 GiB identity gigapage. It jumps to the second page, which
# jumps back, then loads from that page. It loads from the first page
# with MXR = 1, clears MXR and loads again. Both loads with MXR = 0 must
# fault. A failure writes 2 * step + 1 to tohost, where step is the
# number of the failing step below.
#=======================================================================

#include "encoding.h"

#define PTE_LEAF_RWX (PTE_D | PTE_A | PTE_X | PTE_W | PTE_R | PTE_V)
#define PTE_LEAF_XO  (PTE_A | PTE_X | PTE_V)

#define VA_XO0 0xC0000000
#define VA_XO1 0xC0001000

.text
.global _start
.option norvc

_start:
    # 1. setup in M-mode
    li   s2, 1
    # all memory accessible from S-mode
    li   t2, -1
    csrw pmpaddr0, t2
    li   t2, 0x0F
    csrw pmpcfg0, t2
    la   t1, trap_handler
    csrw mtvec, t1

    # l2[2]: identity gigapage for 0x8000_0000 .. 0xBFFF_FFFF
    li   t0, 0x80000000
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_LEAF_RWX
    la   t1, pgtb_l2
    sd   t0, (2*8)(t1)

    # l2[3] -> pgtb_l1 -> pgtb_l0 for 0xC000_0000 .. 0xC01F_FFFF
    la   t0, pgtb_l1
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_V
    sd   t0, (3*8)(t1)
    la   t1, pgtb_l1
    la   t0, pgtb_l0
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_V
    sd   t0, 0(t1)

    # l0[0]: VA_XO0 -> xo_page0, l0[1]: VA_XO1 -> xo_page1, both execute-only
    la   t1, pgtb_l0
    la   t0, xo_page0
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_LEAF_XO
    sd   t0, 0(t1)
    la   t0, xo_page1
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_LEAF_XO
    sd   t0, 8(t1)

    # satp: Sv39, root pgtb_l2
    la   t0, pgtb_l2
    srli t0, t0, 12
    li   t1, 8
    slli t1, t1, 60
    or   t0, t0, t1
    csrw satp, t0
    sfence.vma

    # drop to S-mode at vm_en
    li   t0, MSTATUS_MPP
    csrc mstatus, t0
    li   t0, (MSTATUS_MPP & (MSTATUS_MPP >> 1))
    csrs mstatus, t0
    la   t0, vm_en
    csrw mepc, t0
    mret

vm_en:
    # 2. fetch from VA_XO1, which jumps back to s3
    li   s2, 2
    li   s4, VA_XO1
    la   s3, after_fetch1
    jr   s4
after_fetch1:
    # 3. load from VA_XO1 with MXR = 0
    li   s2, 3
    la   s3, after_load1
    ld   t1, 0(s4)
    # reached only if the load does not fault
    ecall
after_load1:
    # 4. load from VA_XO0 with MXR = 1, which caches its translation
    li   s2, 4
    li   t0, SSTATUS_MXR
    csrs sstatus, t0
    li   s4, VA_XO0
    ld   t1, 0(s4)
    # 5. clear MXR, load from VA_XO0 again
    li   s2, 5
    li   t0, SSTATUS_MXR
    csrc sstatus, t0
    la   s3, after_load0
    ld   t1, 0(s4)
    # reached only if the load does not fault
    ecall
after_load0:
    # 6. done
    li   s2, 6
    ecall

    # s2 = step, s3 = resume address, s4 = expected load fault address
trap_handler:
    csrr t0, mcause
    li   t2, 3
    beq  s2, t2, check_load
    li   t2, 5
    beq  s2, t2, check_load
    li   t2, 6
    beq  s2, t2, check_end
    j    trap_bad

check_load:
    li   t2, CAUSE_LOAD_PAGE_FAULT
    bne  t0, t2, trap_bad
    csrr t1, mtval
    bne  t1, s4, trap_bad
    csrw mepc, s3
    mret

check_end:
    li   t2, CAUSE_SUPERVISOR_ECALL
    bne  t0, t2, trap_bad
    li   x1, 0
    j    exit

trap_bad:
    mv   x1, s2
exit:
    slli x1, x1, 1
    addi x1, x1, 1
    la   t0, tohost
    sd   x1, 0(t0)
self_loop: j self_loop

.balign 4096
xo_page0:
    .dword 0x1122334455667788
.balign 4096
xo_page1:
    jr   s3

.data
.balign 4096
pgtb_l2:        .zero 4096
pgtb_l1:        .zero 4096
pgtb_l0:        .zero 4096

.balign 8; .global tohost;   tohost:   .dword 0;
.balign 8; .global fromhost; fromhost: .dword 0;
