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
#   ras_probe.S
#
#   Directed scenarios for the return address stack. Each one starts with a
#   marker "li t6, 0xS0" (x31) and a nop sled, so that it can be located in
#   a trace or a waveform:
#     A  nested calls through distinct functions, depth 1..8, then returns
#        (deeper than the stack: the oldest return addresses are dropped)
#     B  a caller looping N times (N = 2,4,5,6,7,10) on a leaf call, then
#        returning to its own caller
#     C  call / return in the shadow of a mispredicted branch, both directions
#     D  coroutine: jalr t0,0(ra) and jalr ra,0(t0) (pop then push), then
#        jalr ra,0(ra) (rd = rs1 = x1: push only), balanced frame
#     E  calls behind a long RAW stall: the checkpoints fill, the next call
#        waits
#   The predictions do not change the results: a step counter checks that
#   the control flow reaches every step. Exit code 0 on success.
# ------------------------------------------------------------------------------

#define PUSH_RA addi sp, sp, -16; sw ra, 0(sp)
#define POP_RA  lw ra, 0(sp); addi sp, sp, 16
#define MARK(n) li t6, n; nop; nop; nop; nop

    .text
    .globl main
main:
    addi sp, sp, -32
    sw   ra, 0(sp)
    sw   s0, 4(sp)
    sw   s1, 8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)
    li   s0, 0                      # steps

# ---------------- A: nested depth 1..8 ----------------------------------------
    MARK(0xA0)
    li   s1, 1
a_loop:
    mv   a0, s1
    li   a1, 0
    la   t0, f_table
    slli t1, s1, 2
    add  t0, t0, t1
    lw   t0, 0(t0)
    jalr ra, 0(t0)                  # call f<s1> (jalr rd = x1: push)
    bne  a1, s1, fail               # one level counted per function
    addi s0, s0, 1
    addi s1, s1, 1
    li   t0, 9
    bne  s1, t0, a_loop
    MARK(0xA1)

# ---------------- B: caller with a loop of N leaf calls -------------------------
    MARK(0xB0)
    la   s2, b_counts
b_loop:
    lw   s1, 0(s2)
    beqz s1, b_done
    mv   a0, s1
    call outer_b                    # main -> outer_b -> caller_b -> leaf x N
    addi s0, s0, 1
    addi s2, s2, 4
    MARK(0xB1)
    j    b_loop
b_done:

# ---------------- C: call / ret in the shadow of a mispredicted branch ---------
    MARK(0xC0)
    li   s1, 8
c_loop:
    andi a0, s1, 1
    call ret_in_shadow
    addi s0, s0, 1
    andi a0, s1, 2
    call call_in_shadow
    addi s0, s0, 1
    andi a0, s1, 1
    call call_ret_in_shadow
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, c_loop
    MARK(0xC1)

# ---------------- D: pop+push jalr (coroutine) and jalr ra,0(ra) ---------------
    MARK(0xD0)
    li   s1, 3
d_loop:
    call outer_d
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, d_loop
    MARK(0xD1)

# ---------------- E: checkpoint pool full ---------------------------------------
    MARK(0xE0)
    li   s1, 3
e_loop:
    call burst_e
    addi s0, s0, 1
    addi s1, s1, -1
    bnez s1, e_loop
    MARK(0xE1)

# ---------------- check ----------------------------------------------------------
    # A: 8, B: 6, C: 24, D: 3, E: 3
    li   t0, 8 + 6 + 24 + 3 + 3
    li   a0, 0
    beq  s0, t0, done
fail:
    li   a0, 1
done:
    lw   ra, 0(sp)
    lw   s0, 4(sp)
    lw   s1, 8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    addi sp, sp, 32
    ret

# ---------------- A: f<n> calls f<n-1>, each with its own return address --------
.macro NESTF n, m
f\n:
    PUSH_RA
    addi a1, a1, 1
    addi a0, a0, -1
    beqz a0, 1f
    call f\m
1:  POP_RA
    ret
.endm
    NESTF 8, 7
    NESTF 7, 6
    NESTF 6, 5
    NESTF 5, 4
    NESTF 4, 3
    NESTF 3, 2
    NESTF 2, 1
f1:
    addi a1, a1, 1
    ret

# ---------------- B ----------------------------------------------------------------
outer_b:
    PUSH_RA
    call caller_b
    nop
    POP_RA
    ret                             # outer_b's return: needs main's entry
caller_b:
    PUSH_RA
    mv   s3, a0
1:  call leaf_b
    addi s3, s3, -1
    bnez s3, 1b
    POP_RA
    ret                             # caller_b's return: needs outer_b's entry
leaf_b:
    ret

# ---------------- C (as ras_mispredict_shadow) ------------------------------------
ret_in_shadow:
    bnez a0, 1f
    ret
1:  nop
    ret
call_in_shadow:
    PUSH_RA
    bnez a0, 1f
    call leaf_c1
1:  call leaf_c2
    POP_RA
    ret
call_ret_in_shadow:
    PUSH_RA
    bnez a0, 1f
    call leaf_c1
    POP_RA
    ret
1:  call leaf_c2
    POP_RA
    ret
leaf_c1:
    ret
leaf_c2:
    ret

# ---------------- D ----------------------------------------------------------------
# outer_d calls coro_d; coro_d yields with jalr t0,0(ra) (rd=x5, rs1=x1: pop,
# push), outer_d resumes it with jalr ra,0(t0) (rd=x1, rs1=x5: pop, push); the
# coroutine ends with ret (pop). Then jalr ra,0(ra) (push only) to a leaf.
outer_d:
    PUSH_RA
    li   s3, 4
    call coro_d
d_o:
    beqz s3, d_end
    jalr ra, 0(t0)                  # resume the coroutine
    j    d_o
d_end:
    la   ra, leaf_d
    jalr ra, 0(ra)                  # rd = rs1 = x1: push only
    POP_RA
    ret                             # outer_d's return: needs main's entry
coro_d:
    addi s3, s3, -1
    beqz s3, 1f
    jalr t0, 0(ra)                  # yield
    j    coro_d
1:  ret
leaf_d:
    ret

# ---------------- E ----------------------------------------------------------------
# A divide feeds the next instruction: issue waits, the frontend runs ahead
# over the calls and returns, each taking a checkpoint.
burst_e:
    PUSH_RA
    li   t1, 100000
    li   t2, 7
    div  t3, t1, t2
    add  t4, t3, t3                 # waits for the divide
    call leaf_e1
    call leaf_e2
    call leaf_e3
    call leaf_e4
    call leaf_e5
    call leaf_e6
    POP_RA
    ret
leaf_e1: ret
leaf_e2: ret
leaf_e3: ret
leaf_e4: ret
leaf_e5: ret
leaf_e6: ret

    .data
    .align 2
f_table:
    .word 0, f1, f2, f3, f4, f5, f6, f7, f8
b_counts:
    .word 2, 4, 5, 6, 7, 10, 0
