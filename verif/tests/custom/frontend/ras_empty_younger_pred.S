# ------------------------------------------------------------------------------
#   Copyright 2026 Thales DIS France SAS
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
#
#   Contributors:
#     Yannick Casamatta, Thales - Original Author
# ------------------------------------------------------------------------------
#   ras_empty_younger_pred.S
#
#   A return with an empty return address stack, followed in the same fetch
#   block by a predicted instruction (jal, taken branch).
#
#   The return predicts nothing; the redirection of the fetch must be the
#   target of the younger predicted instruction, never a stale entry of
#   the stack. The return is resolved as mispredicted (it was not
#   predicted), so a wrong redirection only fetches a wrong path that is
#   flushed: the results do not depend on it. The test checks that the
#   control flow reaches every step; a fetch of the stale entry (stale_ret)
#   is visible on the fetch port only.
#
#   The stack is left empty with stale_ret still stored in it: a call to
#   make_stale pushes stale_ret, its return pops it, then returns without
#   calls keep it empty. No call pushes the stack in the loops.
#
#   Cases, each in a loop:
#     1. ret (target: the next instruction) ; jal
#     2. ret (target elsewhere) ; beq backward (predicted taken statically,
#        never executed: the return always flushes it)
#     3. c.jr ra ; c.j (compressed, when the target has C)
#
#   Runs on RV32 and RV64.
# ------------------------------------------------------------------------------

#if __riscv_xlen == 64
#define STORE sd
#define LOAD  ld
#else
#define STORE sw
#define LOAD  lw
#endif

#define ITER 32

    .text
    .globl main
    .option norvc
    .option norelax
main:
    addi sp, sp, -32
    STORE ra, 0(sp)
    STORE s0, 4 * (__riscv_xlen / 32)(sp)
    STORE s1, 8 * (__riscv_xlen / 32)(sp)

    li   s0, 0                  # steps reached

    # stale_ret is pushed then popped: it stays stored in the stack
    call make_stale
stale_ret:
    # Empty the stack: more returns than calls
    .rept 4
    la   ra, 1f
    ret
1:
    .endr

    # ------------------------------------------------------------------
    # 1. ret ; jal, the return going to the jal
    # ------------------------------------------------------------------
    li   s1, ITER
loop1:
    la   ra, ret1_next
    j    ret1_site
    .align 3
ret1_site:
    ret                         # empty stack: not predicted
ret1_next:
    j    jal1_target            # predicted, same fetch block
    j    fail
    .align 3
jal1_target:
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, loop1

    # ------------------------------------------------------------------
    # 2. ret ; beq taken, the return going elsewhere
    # ------------------------------------------------------------------
    li   s1, ITER
loop2:
    la   ra, ret2_target
    j    ret2_site
    .align 3
br2_target:
    j    fail                   # never reached architecturally
    .align 3
ret2_site:
    ret                         # empty stack: not predicted
    beq  zero, zero, br2_target # backward: predicted taken, same fetch block
    j    fail
    .align 3
ret2_target:
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, loop2

#ifdef __riscv_compressed
    # ------------------------------------------------------------------
    # 3. c.jr ra ; c.j, compressed, the return going to the c.j
    # ------------------------------------------------------------------
    li   s1, ITER
loop3:
    la   ra, ret3_next
    j    ret3_site
    .align 3
ret3_site:
    .option push
    .option rvc
    c.jr ra                     # empty stack: not predicted
ret3_next:
    c.j  jal3_target            # predicted, same fetch block
    .option pop
    j    fail
    .align 3
jal3_target:
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, loop3
#else
    addi s0, s0, ITER
#endif

    li   t0, 3 * ITER
    li   a0, 0
    beq  s0, t0, done
fail:
    li   a0, 1
done:
    LOAD ra, 0(sp)
    LOAD s0, 4 * (__riscv_xlen / 32)(sp)
    LOAD s1, 8 * (__riscv_xlen / 32)(sp)
    addi sp, sp, 32
    ret

    .align 3
make_stale:
    ret
