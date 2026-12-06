# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#=======================================================================
#      Fetch from a non-executable page after a load, Sv39
#-----------------------------------------------------------------------
# An instruction fetch from a page whose leaf PTE has X = 0 raises an
# INSTR_PAGE_FAULT (12), with mepc and mtval set to the fetch address.
# This holds even when a load to the same page has already cached the
# translation.
#
# Two 4 KiB pages are mapped R = 1, W = 1, X = 0. The code runs in S-mode
# from a 1 GiB identity gigapage. It jumps to the first page with a cold
# TLB. It loads from the second page, then jumps to it. Both jumps must
# fault. The pages hold "li s2, 99; ecall", so a fetch that does not
# fault reaches trap_bad. A failure writes 3 to tohost.
#=======================================================================

#include "encoding.h"

#define PTE_LEAF_RWX (PTE_D | PTE_A | PTE_X | PTE_W | PTE_R | PTE_V)
#define PTE_LEAF_RW  (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)

#define VA_NX0 0xC0000000
#define VA_NX1 0xC0001000

.text
.global _start
.option norvc

_start:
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

    # l0[0]: VA_NX0 -> nx_page0, l0[1]: VA_NX1 -> nx_page1, both X = 0
    la   t1, pgtb_l0
    la   t0, nx_page0
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_LEAF_RW
    sd   t0, 0(t1)
    la   t0, nx_page1
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, PTE_LEAF_RW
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
    # 1. fetch from VA_NX0, not in any TLB
    li   s2, 1
    li   s4, VA_NX0
    la   s3, after_fetch0
    jr   s4
after_fetch0:
    # 2. load from VA_NX1, which caches its translation
    li   s2, 2
    li   s4, VA_NX1
    ld   t0, 0(s4)
    # 3. fetch from VA_NX1
    li   s2, 3
    la   s3, after_fetch1
    jr   s4
after_fetch1:
    # 4. done
    li   s2, 4
    ecall

    # s2 = step, s3 = resume address, s4 = expected fetch fault address
trap_handler:
    csrr t0, mcause
    li   t2, 1
    beq  s2, t2, check_fetch
    li   t2, 3
    beq  s2, t2, check_fetch
    li   t2, 4
    beq  s2, t2, check_end
    j    trap_bad

check_fetch:
    li   t2, CAUSE_FETCH_PAGE_FAULT
    bne  t0, t2, trap_bad
    csrr t1, mepc
    bne  t1, s4, trap_bad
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
    li   x1, 1
exit:
    slli x1, x1, 1
    addi x1, x1, 1
    la   t0, tohost
    sd   x1, 0(t0)
self_loop: j self_loop

    # executed only if a fetch from an X = 0 page does not fault
.balign 4096
nx_page0:
    li   s2, 99
    ecall
.balign 4096
nx_page1:
    li   s2, 99
    ecall

.data
.balign 4096
pgtb_l2:        .zero 4096
pgtb_l1:        .zero 4096
pgtb_l0:        .zero 4096

.balign 8; .global tohost;   tohost:   .dword 0;
.balign 8; .global fromhost; fromhost: .dword 0;
