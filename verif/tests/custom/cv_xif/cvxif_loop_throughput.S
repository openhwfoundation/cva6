// Copyright 2026 Thales DIS France SAS
//
// SPDX-License-Identifier: SHL-0.51
//
// Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
// (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
// Unless required by applicable law or agreed to in writing, software, hardware and materials
// distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
// governing permissions and limitations under the License.
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Description: Throughput of loops made mostly of coprocessor instructions.
//
// A coprocessor instruction only returns its result after its commit transaction. A stateful one
// also only starts after it. The loops measure how fast the core sends those commits when
// coprocessor instructions follow each other:
//   0. independent long stateless multiplies (cus_mul_long, 16 cycles each).
//   1. chained long multiply-accumulates (cus_macc_long, stateful).
//   2. short stateful accumulator updates (cus_acc_add).
//   3. a mix of coprocessor instructions and core instructions.
//
// The cycles of each loop (mcycle) are stored in loop_cycles[]. These stores are visible in the
// RVFI trace. Exit code = number of the first failing check (0 = pass).
#include "cvxif_macros.h"

#define ITER 32

#if __riscv_xlen == 64
#define STORE sd
#define WORD 8
#else
#define STORE sw
#define WORD 4
#endif

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

#define START csrr s9, mcycle
#define STOP(k)            \
    csrr s10, mcycle;      \
    sub  s10, s10, s9;     \
    STORE s10, (k)*WORD(s11)

    .data
    .align 3
    .globl loop_cycles
loop_cycles:
    .zero 4*8

    .text
    .globl main
main:
    la   s11, loop_cycles
    li   s2, 3
    li   s3, 7

    // ---- 0. independent long stateless multiplies, results summed after the loop
    li   s0, ITER
    li   a2, 0
    li   a3, 0
    li   a4, 0
    li   a5, 0
    START
1:  cus_mul_long t0, s2, s3
    cus_mul_long t1, s2, s3
    cus_mul_long t2, s2, s3
    cus_mul_long t3, s2, s3
    add  a2, a2, t0
    add  a3, a3, t1
    add  a4, a4, t2
    add  a5, a5, t3
    addi s0, s0, -1
    bnez s0, 1b
    STOP(0)
    add  a2, a2, a3
    add  a2, a2, a4
    add  a2, a2, a5
    CHECK(1, a2, 4*21*ITER)

    // ---- 1. chained long multiply-accumulates
    cus_acc_set x0
    li   s0, ITER
    START
1:  cus_macc_long t0, s2, s3
    cus_macc_long t0, s2, s3
    cus_macc_long t0, s2, s3
    cus_macc_long t0, s2, s3
    addi s0, s0, -1
    bnez s0, 1b
    STOP(1)
    CHECK(2, t0, 4*21*ITER)

    // ---- 2. short stateful accumulator updates
    cus_acc_set x0
    li   s0, ITER
    START
1:  cus_acc_add t0, s2
    cus_acc_add t0, s2
    cus_acc_add t0, s2
    cus_acc_add t0, s2
    addi s0, s0, -1
    bnez s0, 1b
    STOP(2)
    CHECK(3, t0, 4*3*ITER)

    // ---- 3. coprocessor instructions mixed with core instructions
    cus_acc_set x0
    li   s0, ITER
    li   a2, 0
    START
1:  cus_mul_long t1, s2, s3
    cus_acc_add t0, s2
    addi a2, a2, 1
    xor  a3, a2, s0
    cus_macc_long t0, s2, s3
    add  a3, a3, t1
    addi s0, s0, -1
    bnez s0, 1b
    STOP(3)
    CHECK(4, t0, 24*ITER)

pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit
