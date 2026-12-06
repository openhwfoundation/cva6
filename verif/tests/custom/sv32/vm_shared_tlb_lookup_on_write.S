# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#=======================================================================
#  Shared TLB lookup in the cycle the page table walker writes it, Sv32
#-----------------------------------------------------------------------
# A shared TLB lookup must compare the tags, PTEs and valid bits of one
# set. If it is issued in the cycle the walker writes another set, the
# SRAMs return the written set while the valid bits come from the looked
# up set, so a superpage entry that sfence.vma invalidated can hit.
#
# Each round:
#  1. sfence.vma, then load from 0x80005000 and 0x40005000: set 5 holds
#     the identity superpage (way 0) and R, VA 0x40000000 -> PA 0x80000000
#     (way 1).
#  2. Remap R to PA 0x80400000 and sfence.vma: set 5 is invalid, its
#     SRAM words stay.
#  3. Load from 0x80006000 and 0xC0006000: set 6 ways 0 and 1 are valid.
#  4. Jump into the 4 KiB code page VA 0x4000, whose last word loads
#     from VA 0x40006000 (R, set 6). The sequential fetch of VA 0x5000
#     walks and writes set 5 while the DTLB miss of the load looks up
#     set 6.
# The load must return NEW_VAL (PA 0x80406000), never OLD_VAL
# (PA 0x80006000, the mapping removed by the sfence.vma). The load
# address depends on a division whose latency grows with the dividend
# (1 << n, n = 0..7), behind 0 to 2 dependent instructions, so the load
# reaches the TLB at a different cycle in each round. A failure writes 3
# to tohost.
#=======================================================================

#define OLD_VAL   0xBADC0DE5
#define NEW_VAL   0x600DF00D
#define NR_N      8
#define NR_E      3

.section .text.init
.global _start
.option norvc

_start:
    la   t0, m_trap
    csrw mtvec, t0
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    li   t0, 0x80400000 + 0x6000
    li   t1, NEW_VAL
    sw   t1, 0(t0)
    # satp: Sv32, ASID 0, root at PA 0x80007000
    li   t0, 0x80080007
    csrw satp, t0
    sfence.vma x0, x0
    # mret to S-mode at s_entry
    li   t0, 0x1800
    csrc mstatus, t0
    li   t0, 0x0800
    csrs mstatus, t0
    la   t0, s_entry
    csrw mepc, t0
    mret

    # S-mode ecall: pass, any other trap: fail
m_trap:
    csrr t0, mcause
    li   t1, 9
    li   x1, 0
    beq  t0, t1, exit
    li   x1, 1
exit:
    slli x1, x1, 1
    addi x1, x1, 1
    la   t0, tohost
    sw   x1, 0(t0)
1:  j    1b

.org 0x1000
s_entry:
    li   s1, 0
round_n:
    li   s2, 0
round:
    # root[0x100] = R -> PA 0x80000000
    li   a0, 0x80007400
    li   t0, 0x200000CF
    sw   t0, 0(a0)
    sfence.vma x0, x0
    li   a0, 0x80005000
    lw   t1, 0(a0)
    li   a0, 0x40005000
    lw   t1, 0(a0)
    # root[0x100] = R -> PA 0x80400000
    li   a0, 0x80007400
    li   t0, 0x201000CF
    sw   t0, 0(a0)
    sfence.vma x0, x0
    li   a0, 0x80006000
    lw   t1, 0(a0)
    li   a0, 0xC0006000
    lw   t1, 0(a0)
    li   a1, 0x40006000
    li   t2, 0
    li   t3, 1
    sll  t3, t3, s1
    li   t5, 1
    la   s0, round_end
    # enter s2 instructions before the division
    li   t0, 0x00004ff0
    slli t1, s2, 2
    sub  t0, t0, t1
    jr   t0
round_end:
    li   t0, NEW_VAL
    bne  t2, t0, fail
    addi s2, s2, 1
    li   t0, NR_E
    bltu s2, t0, round
    addi s1, s1, 1
    li   t0, NR_N
    bltu s1, t0, round_n
    ecall
fail:
    ebreak

# L0 table: L0[4], L0[5] map VA 0x4000, 0x5000 to PA 0x80004000, 0x80005000
.org 0x3000
    .fill 4, 4, 0
    .word 0x200010CF
    .word 0x200014CF

# code page 4, VA 0x4000
.org 0x4fe8
    addi t3, t3, 0
    addi t3, t3, 0
    divu t4, t3, t5
    andi t4, t4, 0
    add  a1, a1, t4
    lw   t2, 0(a1)

# code page 5, VA 0x5000
.org 0x5000
    jr   s0

.org 0x6000
    .word OLD_VAL

# root: root[0] -> L0, root[0x100] = R, root[0x200] and root[0x300]
# map VA 0x80000000 and 0xC0000000 to PA 0x80000000
.org 0x7000
    .word 0x20000C01
    .fill 0xFF, 4, 0
    .word 0x200000CF
    .fill 0xFF, 4, 0
    .word 0x200000CF
    .fill 0xFF, 4, 0
    .word 0x200000CF
    .fill 0xFF, 4, 0



.data
.align 4; .global tohost;   tohost:   .dword 0;
.align 4; .global fromhost; fromhost: .dword 0;
