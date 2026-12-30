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
// A coprocessor instruction whose encoding names a register the coprocessor does not read, while
// that register is still being written by a long instruction of the core.
//
// cus_double_rs1 reads rs1 only; its rs2 field names the destination of a division in flight. The
// coprocessor may accept the instruction since the operand it reads is ready, while the core still
// sees a read-after-write hazard on rs2. Each accepted issue transaction must allocate exactly one
// instruction: a second issue of the same instruction would leave a duplicate entry in the
// coprocessor. A stateful cus_acc_add, encoded with the same unread rs2, must update the
// accumulator once.
// Exit code = number of the first failing check (0 = pass).
#include "cvxif_macros.h"

#define ROUNDS 16

    .text
    .option norvc
    .globl main
main:
    li   s1, 1000000
    li   s2, 7
    li   s3, 5
    li   s4, 0
    cus_acc_set x0
    li   s0, ROUNDS
round:
    div  t2, s1, s2             // long: t2 written late
    cus_double_rs1 t0, s3, t2   // reads s3 only: t0 = 10; rs2 field = t2 (not read)
    // cus_acc_add encoded with rs2 = t2 (not read either): a second issue would add twice
    .insn r CUSTOM_3, 0x2, 0x1, t1, s3, t2
    add  s4, s4, t0
    addi s0, s0, -1
    bnez s0, round
    cus_acc_get a3
    li   t5, 1
    li   t6, 10*ROUNDS
    bne  s4, t6, fail           // one result of 10 per round
    li   t5, 2
    li   t6, 5*ROUNDS
    bne  a3, t6, fail           // one cus_acc_add of 5 per round
    li   t5, 3
    li   t6, 142857
    bne  t2, t6, fail
pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit
