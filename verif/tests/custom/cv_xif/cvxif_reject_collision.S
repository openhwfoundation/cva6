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
// An instruction rejected by the coprocessor traps as an illegal instruction while a result of an
// older accepted instruction is on its way back.
//
// Each round issues a variable latency coprocessor instruction (cus_wait, LAT+1 cycles), DIST
// instructions of the core, then an instruction the coprocessor rejects. Sweeping LAT and DIST
// makes the result of cus_wait arrive in every cycle around the rejection, while cus_wait is still
// in the scoreboard. The trap handler skips the rejected instruction; the result of cus_wait must
// still be written and the round must end. Exit code = number of the first failing check (0 =
// pass).
#include "cvxif_macros.h"

#define MAX_LAT  8
#define MAX_DIST 6
// custom-3 encoding, funct3 = 7: not decoded by the example coprocessor
#define REJECTED .insn r CUSTOM_3, 0x7, 0x0, x0, x0, x0

    .text
    .globl main
main:
    // count the illegal instruction traps in s5, skip the faulting instruction
    la   t0, trap_handler
    csrw mtvec, t0
    li   s5, 0
    li   s2, 0x5a5a
    li   t5, 1
    .set lat, 0
    .rept MAX_LAT
    .set dist, 0
    .rept MAX_DIST
    li   s0, lat
    li   s3, 0
    cus_wait s3, s2, s0         // s3 <= s2 after lat+1 cycles
    .rept dist
    addi s6, s6, 1
    .endr
    REJECTED                    // rejected: illegal instruction trap
    add  s4, s3, x0             // needs the result of cus_wait
    bne  s4, s2, fail
    .set dist, dist+1
    .endr
    .set lat, lat+1
    .endr
    li   t5, 2
    li   t6, MAX_LAT*MAX_DIST
    bne  s5, t6, fail           // one trap per round
pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit

    .align 4
trap_handler:
    csrr t3, mcause
    li   t4, 2                  // illegal instruction
    bne  t3, t4, trap_fail
    addi s5, s5, 1
    csrr t3, mepc
    addi t3, t3, 4
    csrw mepc, t3
    mret
trap_fail:
    li   a0, 3
    jal  exit
