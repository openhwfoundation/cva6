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
// Description: Latency of coprocessor instructions placed behind long instructions of the core.
//
// A stateful coprocessor instruction starts once it has received its commit transaction. The
// result of any coprocessor instruction is returned after that commit. Each loop puts coprocessor
// instructions behind a division they do not depend on. Their time shows when the core sends
// their commit: at the head of the scoreboard, or as soon as no older instruction can kill them.
//
// The cycles of each loop (mcycle) are stored in early_commit_cycles[]. These stores are visible
// in the RVFI trace. Exit code = number of the first failing check (0 = pass).
#include "cvxif_macros.h"

#define ITER 64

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

    .data
    .align 3
    .globl early_commit_cycles
early_commit_cycles:            // div, acc, macc, mul
    .zero 4*8

    .text
    .globl main
main:
    la   s11, early_commit_cycles
    li   s1, 1000000
    li   s2, 7
    li   s3, 3

    // ---- divisions alone
    li   s0, ITER
    csrr s9, mcycle
1:  div  t0, s1, s2
    addi s0, s0, -1
    bnez s0, 1b
    csrr s10, mcycle
    sub  s10, s10, s9
    STORE s10, 0*WORD(s11)
    CHECK(1, t0, 142857)

    // ---- stateful accumulator update behind each division
    cus_acc_set x0              # ACC = 0
    li   s0, ITER
    csrr s9, mcycle
1:  div  t0, s1, s2
    cus_acc_add t1, s3          # ACC += 3
    addi s0, s0, -1
    bnez s0, 1b
    csrr s10, mcycle
    sub  s10, s10, s9
    STORE s10, 1*WORD(s11)
    CHECK(2, t1, 3*ITER)

    // ---- stateful long multiply-accumulate behind each division
    cus_acc_set x0
    li   s0, ITER
    csrr s9, mcycle
1:  div  t0, s1, s2
    cus_macc_long t1, s3, s2    # ACC += 21
    addi s0, s0, -1
    bnez s0, 1b
    csrr s10, mcycle
    sub  s10, s10, s9
    STORE s10, 2*WORD(s11)
    CHECK(3, t1, 21*ITER)

    // ---- stateless long multiply behind each division
    li   t2, 0
    li   s0, ITER
    csrr s9, mcycle
1:  div  t0, s1, s2
    cus_mul_long t1, s3, s2     # 21
    add  t2, t2, t1
    addi s0, s0, -1
    bnez s0, 1b
    csrr s10, mcycle
    sub  s10, s10, s9
    STORE s10, 3*WORD(s11)
    CHECK(4, t2, 21*ITER)

pass:
    li a0, 0
    jal exit
fail:
    mv a0, t5
    jal exit
