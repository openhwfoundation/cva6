# ------------------------------------------------------------------------------
#   Copyright 2026 National University of Singapore
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
#
#   Contributors:
#     Flavien Solt, National University of Singapore - Original Author
# ------------------------------------------------------------------------------
#   sdtrig_back_to_back_access.S
#
#   An address trigger on the second of two back-to-back memory accesses
#   breaks on that access: mepc is the second instruction, mtval 0 or the
#   address it accesses. The first access misses in the TLB (sfence.vma
#   before each pair), so the load or store unit still holds it when the
#   second access is issued.
#
#   Pairs: store then store (store trigger), load then load (load trigger),
#   load then store (store trigger), store then load (load trigger).
#
#   With an MMU the pairs run in S-mode through an identity superpage (Sv39
#   on RV64, Sv32 on RV32); without one, in M-mode.
#
#   Requires Sdtrig, SdtrigMcontrol6, SdtrigMcontrol6LoadAddr and
#   SdtrigMcontrol6Store.
#   Exit code: 0 on success, else 4 * pair + check, check 1 for no
#   breakpoint, 2 for a wrong mepc and 3 for a wrong mtval.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

#define T_LOAD   TDATA1_VAL(6, 0, 0, 0x0000059)     /* type 6, m, s, u, load */
#define T_STORE  TDATA1_VAL(6, 0, 0, 0x000005a)     /* type 6, m, s, u, store */
#define T_OFF    TDATA1_VAL(6, 0, 0, 0x0000040)     /* type 6, no operation */

# PAIR k, tdata1, label, check: arm trigger 0 on watched + 8, run the pair at
# label (it ends with ecall), then check one breakpoint on label + 4.
.macro PAIR k, td1, label, check
    li   s2, 0
    li   s3, 0
    li   s4, 0
    csrw 0x7a0, zero
    la   t1, watched
    addi t1, t1, 8
    csrw 0x7a2, t1
    li   t1, \td1
    csrw 0x7a1, t1
    la   s11, \check
    la   t1, \label
    j    run_pair
\check:
    la   t0, \label
    addi t0, t0, 4
    li   a0, 4 * \k + 1
    beqz s2, fail
    li   a0, 4 * \k + 2
    bne  s3, t0, fail
    li   a0, 4 * \k + 3
    la   t1, watched
    addi t1, t1, 8
    beqz s4, 1f
    bne  s4, t1, fail
1:
.endm

    .text
    .option norvc

    .globl main
main:
    addi sp, sp, -16
    SREG ra, 0(sp)
    la   t0, trap_handler
    csrw mtvec, t0
    li   s5, 0                  # privilege of the pairs: 0 = M, 1 = S
    la   s6, watched

    # PMP: all of memory RWX for S-mode (the writes are skipped when there
    # is no PMP entry), then translation if satp keeps the mode
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f               # NAPOT, R, W, X
    csrw pmpcfg0, t0
    la   t0, root
    srli t0, t0, 12
#if __riscv_xlen == 64
    li   t1, 8 << 60            # Sv39
#else
    li   t1, 1 << 31            # Sv32
#endif
    or   t0, t0, t1
    csrw satp, t0
    li   t2, 0
    csrr t2, satp
    bne  t2, t0, 1f
    li   s5, 1
1:

    PAIR 0, T_STORE, pair0, check0
    PAIR 1, T_LOAD,  pair1, check1
    PAIR 2, T_STORE, pair2, check2
    PAIR 3, T_LOAD,  pair3, check3
    li   a0, 0

fail:
    csrw 0x7a0, zero
    li   t1, T_OFF
    csrw 0x7a1, t1
    csrw satp, zero
    LREG ra, 0(sp)
    addi sp, sp, 16
    ret

    # run the pair at t1 in S-mode (s5 = 1) or in M-mode
run_pair:
    beqz s5, 1f
    csrw mepc, t1
    li   t0, 0x1800             # MPP
    csrc mstatus, t0
    li   t0, 0x0800             # MPP = S
    csrs mstatus, t0
    sfence.vma
    mret
1:  jr   t1

    .align 2
pair0:
    sw   zero, 0(s6)
    sw   zero, 8(s6)
    ecall
pair1:
    lw   t2, 0(s6)
    lw   t2, 8(s6)
    ecall
pair2:
    lw   t2, 0(s6)
    sw   zero, 8(s6)
    ecall
pair3:
    sw   zero, 0(s6)
    lw   t2, 8(s6)
    ecall

    # --------------------------------------------------------------------
    # Breakpoint: count it, keep the first mepc and mtval, disarm trigger 0
    # and resume at mepc. ecall (from S or M): go to the check at s11. Other
    # traps (PMP or satp writes without the feature): skip the instruction.
    # t5 and t6 are scratch.
    # --------------------------------------------------------------------
    .align 6
trap_handler:
    csrr t5, mcause
    li   t6, 3
    bne  t5, t6, 2f
    bnez s2, 1f
    csrr s3, mepc
    csrr s4, mtval
1:  addi s2, s2, 1
    csrw 0x7a0, zero
    li   t5, T_OFF
    csrw 0x7a1, t5
    mret
2:  li   t6, 8                  # ecall from U is not used
    bltu t5, t6, 3f
    li   t6, 11
    bgtu t5, t6, 3f
    li   t5, 0x1800             # back in M-mode
    csrs mstatus, t5
    csrw mepc, s11
    mret
3:  csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret

    .data
    .align 3
watched:
    .dword 0
    .dword 0

    .align 12
root:
#if __riscv_xlen == 64
    # Sv39: identity 1 GiB pages, V R W X A D, no U
    .dword 0
    .dword 0
    .dword (0x80000000 >> 2) | 0xcf
    .fill 509, 8, 0
#else
    # Sv32: identity 4 MiB page at 0x80000000, V R W X A D, no U
    .fill 0x200, 4, 0
    .word (0x80000000 >> 2) | 0xcf
    .fill 0x1ff, 4, 0
#endif
