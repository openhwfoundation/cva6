# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# Multiple TLB entries can match a load after a page-table update without
# SFENCE.VMA. Both translations here map to the same physical word, so
# either choice must return the same value. Also check a physical M-mode
# load while two ASIDs have cached translations for its address.

#include "encoding.h"

#define LEAF (PTE_D | PTE_A | PTE_X | PTE_W | PTE_R | PTE_V)

.macro check_load addr, expected
    ld   t0, 0(\addr)
    li   t1, \expected
    bne  t0, t1, fail
.endm

.text
.global _start
.option norvc

_start:
    la   t0, trap
    csrw mtvec, t0
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x0f
    csrw pmpcfg0, t0

    # Identity-map the image at 0x80000000. Map the same data at
    # 0x40000000 + offset through a separate three-level walk.
    la   t0, root
    li   s3, ((0x80000000 >> 2) | LEAF)
    sd   s3, (2*8)(t0)
    la   s4, level1
    srli t1, s4, 2
    ori  t1, t1, PTE_V
    sd   t1, (1*8)(t0)
    la   t1, level0
    srli s5, t1, 2
    ori  s5, s5, PTE_V
    sd   s5, 0(s4)

    la   s0, first
    li   t2, 0x40000000
    sub  s1, s0, t2
    li   t2, 4096
    add  s2, s1, t2
    srli t2, s1, 12
    andi t2, t2, 511
    slli t2, t2, 3
    add  s6, t1, t2
    srli s7, s0, 2
    ori  s7, s7, LEAF
    sd   s7, 0(s6)

    srli t0, t0, 12
    li   s8, ((8 << 60) | (1 << 44))
    or   s8, s8, t0
    li   s9, ((8 << 60) | (2 << 44))
    or   s9, s9, t0
    csrw satp, s8
    sfence.vma
    li   t0, MSTATUS_MPP
    csrc mstatus, t0
    li   t0, (MSTATUS_MPP & (MSTATUS_MPP >> 1))
    csrs mstatus, t0
    la   t0, supervisor
    csrw mepc, t0
    mret

supervisor:
    # Cache a 4 KiB translation, then fill a 2 MiB translation through
    # the next page. Both entries now cover the first address.
    check_load s1, 11
    sd   s3, 0(s4)
    fence
    check_load s2, 22
    check_load s1, 11

    # Restore the 4 KiB mapping. Cache it under ASID 1, then make it
    # global and fill it under ASID 2 before returning to ASID 1.
    sd   s5, 0(s4)
    sfence.vma
    check_load s1, 11
    ori  t0, s7, PTE_G
    sd   t0, 0(s6)
    fence
    csrw satp, s9
    check_load s1, 11
    csrw satp, s8
    check_load s1, 11

    # Cache the identity mapping under both ASIDs. M-mode bypasses
    # translation even when both entries match the physical address.
    sfence.vma
    check_load s0, 11
    csrw satp, s9
    check_load s0, 11
    csrw satp, s8
    ecall

trap:
    csrr t0, mcause
    li   t1, CAUSE_SUPERVISOR_ECALL
    bne  t0, t1, fail
    check_load s0, 11
    li   t1, 1
    j    exit
fail:
    li   t1, 3
exit:
    la   t0, tohost
    sd   t1, 0(t0)
1:  j    1b

.data
.align 12
root:   .zero 4096
level1: .zero 4096
level0: .zero 4096
first:  .dword 11
.align 12
second: .dword 22

.align 4; .global tohost;   tohost:   .dword 0;
.align 4; .global fromhost; fromhost: .dword 0;
