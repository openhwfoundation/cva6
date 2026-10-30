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
// Sdtrig triggers raise their exception at commit on a stateful coprocessor instruction that is
// already at the head of the scoreboard. The action is 0 (breakpoint exception, M-mode).
//
// The coprocessor applies a stateful instruction once it gets its commit with commit_kill = 0.
// After that, the instruction must never be killed. So the core must hold back that commit while
// a trigger is about to raise its exception on the head. Otherwise the instruction is applied,
// killed by the trap, and executed again after the handler. The accumulator is then updated
// twice.
//
//   1. etrigger on the illegal instruction cause. It replaces the trap by a breakpoint. It is
//      still armed when the handler starts, so it fires again on the first instruction of the
//      handler, a cus_acc_add. Each handler entry that runs to its end applies it exactly once.
//   2. load data trigger. Its breakpoint is taken on the instruction after the load, a
//      cus_acc_add.
//   3. icount trigger landing on a long stateful instruction (cus_macc_long). This instruction
//      stays at the head while it runs.
//
// The breakpoint handler disarms the trigger and returns to the same mepc. Exit code = number of
// the first failing check (0 = pass), 99 = unexpected trap.
#include "cvxif_macros.h"

#if __riscv_xlen == 64
#define TDATA1_VAL(type, low) (((type) << 60) | (low))
#else
#define TDATA1_VAL(type, low) (((type) << 28) | (low))
#endif

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

#define ETRIGGER_M   TDATA1_VAL(5, 0x0000200)  // m, action 0
#define LOAD_DATA_M  TDATA1_VAL(6, 0x0200041)  // select, m, load, match 0, action 0
#define ICOUNT_M(n)  TDATA1_VAL(3, ((n) << 10) | (1 << 9))

    .text
    .option norvc
    .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s1, 7

    // ---- 1. etrigger: breakpoints land on cus_acc_add, first instruction of the handler
    li   s5, 0                  // handler entries that ran to the end
    cus_acc_set x0
    csrw tselect, x0
    li   t0, 0x4                // cause 2: illegal instruction
    csrw tdata2, t0
    li   t0, ETRIGGER_M
    csrw tdata1, t0
    .word 0x00000000            // illegal
    csrw tdata2, x0             // the handler empties it too
    cus_acc_get a3
    li   t5, 1
    beqz s5, fail               // the handler ran
    li   t6, 7
    mul  t6, t6, s5             // ACC = 7 per completed handler entry
    li   t5, 2
    bne  a3, t6, fail

    // ---- 2. load data trigger: the breakpoint lands on the cus_acc_add after the load
    li   s5, 0
    cus_acc_set x0
    csrw tselect, x0
    li   t0, 0x12345678
    csrw tdata2, t0
    li   t0, LOAD_DATA_M
    csrw tdata1, t0
    la   t1, watched
    lw   t2, 0(t1)              // matches: breakpoint taken on the next instruction
    cus_acc_add a2, s1
    csrw tdata1, x0
    cus_acc_get a3
    CHECK(3, s5, 1)
    CHECK(4, a3, 14)            // handler's cus_acc_add + this one, each once

    // ---- 3. icount landing on cus_macc_long (16 cycles at the head)
    li   s5, 0
    cus_acc_set x0
    li   t0, ICOUNT_M(1)
    csrw tselect, x0
    csrw tdata1, t0
    addi t3, x0, 1              // retires: count 1 -> 0
    cus_macc_long a2, s1, s1    // breakpoint: ACC += 49 once
    csrw tdata1, x0
    cus_acc_get a3
    CHECK(5, s5, 1)
    CHECK(6, a3, 56)            // handler's cus_acc_add (7) + 49, each once

pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit

    // Every completed entry applied the cus_acc_add at its top once. A breakpoint taken on that
    // cus_acc_add kills it before it is applied, and re-enters here.
    .align 6
trap_handler:
    cus_acc_add a2, s1
    addi s5, s5, 1
    csrw tdata2, x0             // etrigger: empty the cause mask, keep the type
    csrr t3, mcause
    li   t4, 3
    beq  t3, t4, breakpoint
    li   t4, 2
    bne  t3, t4, trap_fail
    csrr t3, mepc               // illegal instruction: step over it
    addi t3, t3, 4
    csrw mepc, t3
    li   t3, 0x1800             // MPP = M: a nested trap returned with MPP = U
    csrs mstatus, t3
    mret
breakpoint:
    csrr t3, mepc
    la   t4, trap_handler
    beq  t3, t4, 1f             // on the handler itself: return there
    csrr t4, tdata1             // load data / icount: disarm, re-execute mepc
    srli t4, t4, (__riscv_xlen - 4)
    li   t6, 5
    beq  t4, t6, 1f             // etrigger: keep the type (see sdtrig_etrigger.S)
    csrw tdata1, x0
1:  li   t3, 0x1800             // MPP = M: a nested trap returned with MPP = U
    csrs mstatus, t3
    mret
trap_fail:
    li   a0, 99
    jal  exit

    .data
    .align 3
watched:
    .word 0x12345678
