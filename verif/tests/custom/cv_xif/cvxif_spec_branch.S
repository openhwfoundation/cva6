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
// Description:
// CV-X-IF speculation under mispredicted branches. There are two kinds of cases:
//   - Many short loops with a mispredicted exit. Stateful coprocessor instructions sit right
//     after the branch, on the wrong path.
//   - Branches resolved late, because a long coprocessor instruction produces their operand.
//     A stateful coprocessor instruction sits on the predicted path, which is wrong.
// The accumulator must only see the instructions that are architecturally executed.
// Exit code = number of the first failing check (0 = pass).

#include "cvxif_macros.h"

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

  .globl main
main:
    li a0, 0
    cus_acc_set a0              // ACC = 0
    li s0, 1
    li s9, 0                    // architectural count of cus_acc_add executed

    // ---- 1. 8 loops of 3 iterations. On exit, the backward branch is predicted taken.
    //         The fall-through instructions are on the correct path. The instructions at the
    //         loop head after the mispredicted exit are on the wrong path.
    li s1, 8
1:
    li s2, 3
2:
    cus_acc_add a1, s0          // architectural: 8*3 = 24 times
    addi s9, s9, 1
    addi s2, s2, -1
    bnez s2, 2b
    addi s1, s1, -1
    bnez s1, 1b
    cus_acc_get a2
    CHECK(1, a2, 24)
    CHECK(2, s9, 24)

    // ---- 2. alternating forward branch, data dependent. The coprocessor instruction comes
    //         just after the branch in program order, on one of the two paths.
    li s1, 16
    li s3, 0
3:
    andi t0, s1, 1
    beqz t0, 4f                 // taken every other iteration: frequent mispredicts
    cus_acc_add a1, s0          // executed when s1 is odd: 8 times
    addi s3, s3, 1
4:
    addi s1, s1, -1
    bnez s1, 3b
    cus_acc_get a2
    CHECK(3, a2, 32)            // 24 + 8
    CHECK(4, s3, 8)

    // ---- 3. branch resolved late, several times. It depends on a long coprocessor result.
    //         Stateful coprocessor instructions are on the wrong path.
    li s1, 6
    li s4, 1000
5:
    li a3, 1
    cus_mul_long t1, a3, a3     // t1 = 1 after 16 cycles
    bnez t1, 6f                 // always taken, resolved late
    cus_acc_add a1, s4          // WRONG PATH
    cus_macc_long a1, s4, s4    // WRONG PATH (stateful + long)
6:
    addi s1, s1, -1
    bnez s1, 5b
    cus_acc_get a2
    CHECK(5, a2, 32)

    // ---- 4. same with the branch NOT taken but predicted taken after training
    li s1, 6
7:
    li a3, 0
    cus_mul_long t1, a3, a3     // t1 = 0 late
    bnez t1, 8f                 // never taken
    cus_acc_add a1, s0          // architectural: 6 times
8:
    addi s1, s1, -1
    bnez s1, 7b
    cus_acc_get a2
    CHECK(6, a2, 38)

pass:
    li a0, 0
    jal exit
fail:
    mv a0, t5
    jal exit
