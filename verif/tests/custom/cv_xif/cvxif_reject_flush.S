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
// Description: A flush while a rejected coprocessor instruction is older than accepted ones.
//
// Each round issues a long instruction of the core, then a rejected coprocessor instruction, then
// accepted stateful coprocessor instructions. The rejected one traps (illegal instruction), and
// the trap flushes the younger ones. The core kills the oldest pending instruction, which is the
// rejected one. The coprocessor does not know this id, but it must still kill every uncommitted
// instruction it holds. The handler skips the rejected instruction. The accumulator must count
// each cus_acc_add exactly once.
// Exit code = number of the first failing check (0 = pass).
#include "cvxif_macros.h"

#define ROUNDS 16
// custom-3 encoding, funct3 = 7: not decoded by the example coprocessor
#define REJECTED .insn r CUSTOM_3, 0x7, 0x0, x0, x0, x0

    .text
    .option norvc
    .globl main
main:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s5, 0                  // illegal instruction traps
    li   s1, 1000000
    li   s2, 7
    li   s3, 3
    cus_acc_set x0
    li   s0, ROUNDS
round:
    div  t0, s1, s2             // long: keeps the following instructions in flight
    REJECTED
    cus_acc_add t1, s3          // killed by the trap, executed again after it
    cus_acc_add t1, s3
    addi s0, s0, -1
    bnez s0, round
    cus_acc_get a3
    li   t5, 1
    li   t6, ROUNDS
    bne  s5, t6, fail           // one trap per round
    li   t5, 2
    li   t6, 6*ROUNDS
    bne  a3, t6, fail           // 2 x 3 per round, each applied once
pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit

    .align 4
trap_handler:
    csrr t3, mcause
    li   t4, 2
    bne  t3, t4, trap_fail
    addi s5, s5, 1
    csrr t3, mepc
    addi t3, t3, 4
    csrw mepc, t3
    mret
trap_fail:
    li   a0, 3
    jal  exit
