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
// A Sdtrig icount trigger (action 0 = breakpoint exception, m = 1) raises its exception at
// commit. It lands on the instruction after the count-th retired instruction. When this is a
// stateful coprocessor instruction (cus_acc_add), that instruction is not executed. The trap
// handler disarms the trigger and returns to the same mepc. So the instruction is executed
// exactly once afterwards.
// A CV-X-IF compliant core must not commit (commit_kill = 0) a coprocessor instruction that the
// trap then kills. Otherwise the accumulator is applied twice.
//
// icount encoding (RV32, tdata1 type = 3, RISC-V Debug Specification 1.0):
//   type[31:28] = 3, hit[24], count[23:10], m[9], pending[8], s[7], u[6], action[5:0] (0 = breakpoint)
// count = N: the N instructions after the tdata1 write retire. The (N+1)-th takes the breakpoint.
//
// Variants v = 1..6: count 1, 2, 3 on back-to-back cus_acc_add, then mixed with addi.
// Exit code = 10*v + k (k = failing check of the variant), 99 = unexpected trap, 0 = pass.

#include "cvxif_macros.h"

#define ICOUNT(n) ((3 << 28) | ((n) << 10) | (1 << 9))

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

// dense: 4 x cus_acc_add of 7, so ACC = 28. The trap lands on cus_acc_add number count+1.
#define VARIANT_DENSE(v, n)       \
    li   s5, 0;                   \
    li   a0, 0;                   \
    cus_acc_set a0;               \
    li   s1, 7;                   \
    li   a2, 0;                   \
    li   t0, ICOUNT(n);           \
    csrw tselect, x0;             \
    csrw tdata1, t0;              \
    cus_acc_add a2, s1;           \
    cus_acc_add a2, s1;           \
    cus_acc_add a2, s1;           \
    cus_acc_add a2, s1;           \
    cus_acc_get a3;               \
    CHECK(10*(v)+1, s5, 1);       \
    CHECK(10*(v)+2, a2, 28);      \
    CHECK(10*(v)+3, a3, 28)

// interleaved: acc_add, addi, acc_add, addi, acc_add, so ACC = 21 and s2 = 2.
// count 1: trap on the 1st addi, while the younger acc_add #2 is in flight.
// count 2: trap on acc_add #2. count 3: trap on the 2nd addi.
#define VARIANT_MIX(v, n)         \
    li   s5, 0;                   \
    li   a0, 0;                   \
    cus_acc_set a0;               \
    li   s1, 7;                   \
    li   a2, 0;                   \
    li   s2, 0;                   \
    li   t0, ICOUNT(n);           \
    csrw tselect, x0;             \
    csrw tdata1, t0;              \
    cus_acc_add a2, s1;           \
    addi s2, s2, 1;               \
    cus_acc_add a2, s1;           \
    addi s2, s2, 1;               \
    cus_acc_add a2, s1;           \
    cus_acc_get a3;               \
    CHECK(10*(v)+1, s5, 1);       \
    CHECK(10*(v)+2, a2, 21);      \
    CHECK(10*(v)+3, a3, 21);      \
    CHECK(10*(v)+4, s2, 2)

  .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0

    VARIANT_DENSE(1, 1)
    VARIANT_DENSE(2, 2)
    VARIANT_DENSE(3, 3)
    VARIANT_MIX(4, 1)
    VARIANT_MIX(5, 2)
    VARIANT_MIX(6, 3)

pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit

    // breakpoint (cause 3): count it, disarm the trigger, re-execute the same instruction
    .align 4
trap_handler:
    csrr t3, mcause
    li   t4, 3
    bne  t3, t4, trap_fail
    addi s5, s5, 1
    csrw tdata1, x0
    mret
trap_fail:
    li   a0, 99
    jal  exit
