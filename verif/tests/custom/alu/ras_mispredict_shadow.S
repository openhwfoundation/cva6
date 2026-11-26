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
#   ras_mispredict_shadow.S
#
#   Calls and returns on the wrong path of a mispredicted branch. The frontend
#   pushes and pops the return address stack for them before the branch is
#   resolved; the misprediction restores the stack, so that the returns on the
#   right path are predicted again.
#
#   The predictions do not change the results: the test checks that the
#   control flow reaches every step in order. The cases exercise each
#   restoration path: a return, a call, and a call followed by a return in
#   the shadow of a branch; more calls in the shadow than checkpoints; a
#   mispredicted call through a register, which restores its own push; and
#   calls nested deeper than the stack.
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
#define STORE_RA STORE ra, 0(sp)
#define LOAD_RA  LOAD ra, 0(sp)

#define PUSH_RA addi sp, sp, -16; STORE_RA
#define POP_RA  LOAD_RA; addi sp, sp, 16

    .text
    .globl main
main:
    # s0 and s1 belong to the caller
    PUSH_RA
    STORE s0, 4 * (__riscv_xlen / 32)(sp)
    STORE s1, 8 * (__riscv_xlen / 32)(sp)
    li   s0, 0                  # steps reached
    li   s1, 16                 # iterations: the predictors learn, then
                                # the branch pattern changes under them

loop:
    # A return in the shadow of a forward branch, predicted not taken
    # statically, taken one iteration in two
    andi a0, s1, 1
    call ret_in_shadow
    addi s0, s0, 1

    # A call in the shadow
    andi a0, s1, 2
    call call_in_shadow
    addi s0, s0, 1

    # A call then a return in the shadow
    andi a0, s1, 1
    call call_ret_in_shadow
    addi s0, s0, 1

    # More calls in the shadow than checkpoints: the last ones wait
    andi a0, s1, 1
    call many_calls_in_shadow
    addi s0, s0, 1

    # A call through a register to one of two functions: the BTB keeps the
    # last target, so the call is mispredicted when the target changes
    andi t0, s1, 1
    la   t1, leaf_a
    la   t2, leaf_b
    mv   t3, t1
    beqz t0, 1f
    mv   t3, t2
1:  jalr ra, 0(t3)
    addi s0, s0, 1

    # Calls nested deeper than the stack
    li   a0, 4
    call nest
    addi s0, s0, 1

    addi s1, s1, -1
    bnez s1, loop

    # Six steps per iteration
    li   t0, 6 * 16
    li   a0, 0
    beq  s0, t0, done
fail:
    li   a0, 1
done:
    LOAD s0, 4 * (__riscv_xlen / 32)(sp)
    LOAD s1, 8 * (__riscv_xlen / 32)(sp)
    POP_RA
    ret

ret_in_shadow:
    bnez a0, 1f
    ret
1:  nop
    ret

call_in_shadow:
    PUSH_RA
    bnez a0, 1f
    call leaf_a
1:  call leaf_b
    POP_RA
    ret

call_ret_in_shadow:
    PUSH_RA
    bnez a0, 1f
    call leaf_a
    POP_RA
    ret
1:  call leaf_b
    POP_RA
    ret

many_calls_in_shadow:
    PUSH_RA
    bnez a0, 1f
    call leaf_a
    call leaf_a
    call leaf_a
    call leaf_a
    call leaf_a
    call leaf_a
1:  call leaf_b
    POP_RA
    ret

nest:
    PUSH_RA
    addi a0, a0, -1
    beqz a0, 1f
    call nest
1:  POP_RA
    ret

leaf_a:
    ret

leaf_b:
    ret
