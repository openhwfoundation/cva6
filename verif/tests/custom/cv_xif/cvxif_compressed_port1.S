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
// 16-bit instructions the decoder cannot handle on fetch port 1 of a superscalar core.
//
// Only fetch port 0 has the CV-X-IF compressed interface. A compressed custom instruction
// (cus_cnop, cus_cadd) on port 1 is held, and goes to port 0 in the next cycle. An illegal
// 16-bit instruction is handled the same way, then traps.
// Each section puts such instructions after a 16-bit or 32-bit core instruction, at both
// 2-byte alignments, several in a row. Straight-line code follows, with no flush. RVFI must
// give the right encoding for each next instruction (Spike in tandem checks it).
// The test checks the results and the traps (mcause, mepc).
// Exit code: number of the first failing check (0 = pass).
//
// The compressed custom instructions use the C0 encodings with funct3 = 111 (c.fsw on RV32F,
// c.sd on RV64). The test is meant for RV32 with RVC and without F.
#include "cvxif_macros.h"

// c.unimp: illegal 16-bit instruction. The coprocessor rejects it too.
#define C_ILLEGAL .2byte 0x0000

    .text
    .globl main
main:
    // count the illegal instruction traps in s5, the last mepc in s9
    la   t0, trap_handler
    csrw mtvec, t0
    li   s5, 0
    li   s9, 0
    .option push
    // No linker relaxation, to keep the .balign placements
    .option norelax

    // ---- 1: cus_cadd after a 16-bit core instruction, 4-byte aligned ----
    li   t5, 1
    li   a0, 1
    li   a1, 2
    li   a2, 0
    .balign 8
    .option rvc
    c.addi a2, 1
    cus_cadd a0, a1             // a0 = 3
    c.addi a2, 1
    cus_cadd a0, a1             // a0 = 5
    c.addi a2, 1
    cus_cadd a0, a1             // a0 = 7
    c.addi a2, 1
    cus_cadd a0, a1             // a0 = 9
    .option norvc
    addi a3, a0, 1
    addi a3, a3, 1
    addi a3, a3, 1
    addi a3, a3, 1
    li   t0, 9
    bne  a0, t0, fail
    li   t0, 4
    bne  a2, t0, fail
    li   t0, 13
    bne  a3, t0, fail

    // ---- 2: the same at a 4-byte boundary + 2 ----
    li   t5, 2
    li   a0, 10
    li   a1, 3
    li   a2, 0
    .balign 8
    .option rvc
    c.nop
    c.addi a2, 2
    cus_cadd a0, a1             // a0 = 13
    c.addi a2, 2
    cus_cadd a0, a1             // a0 = 16
    c.addi a2, 2
    cus_cadd a0, a1             // a0 = 19
    .option norvc
    addi a3, a0, 2
    addi a3, a3, 2
    addi a3, a3, 2
    li   t0, 19
    bne  a0, t0, fail
    li   t0, 6
    bne  a2, t0, fail
    li   t0, 25
    bne  a3, t0, fail

    // ---- 3: cus_cnop and cus_cadd after 32-bit instructions, both alignments ----
    li   t5, 3
    li   a0, 0
    li   a1, 5
    li   a4, 0
    .balign 8
    addi a4, a4, 1
    .option rvc
    cus_cnop
    .option norvc
    addi a4, a4, 1
    .option rvc
    cus_cadd a0, a1             // a0 = 5
    c.nop
    .option norvc
    addi a4, a4, 1
    .option rvc
    cus_cadd a0, a1             // a0 = 10
    .option norvc
    addi a4, a4, 1
    .option rvc
    cus_cnop
    .option norvc
    addi a4, a4, 1
    addi a4, a4, 1
    addi a4, a4, 1
    li   t0, 10
    bne  a0, t0, fail
    li   t0, 7
    bne  a4, t0, fail

    // ---- 4: runs of compressed custom instructions ----
    li   t5, 4
    li   a0, 0
    li   a1, 1
    li   a5, 100
    li   a6, 7
    .balign 8
    .option rvc
    c.nop
    cus_cnop
    cus_cnop
    cus_cnop
    cus_cadd a0, a1             // a0 = 1
    cus_cadd a0, a1             // a0 = 2
    cus_cadd a0, a1             // a0 = 3
    cus_cadd a5, a6             // a5 = 107
    cus_cadd a0, a1             // a0 = 4
    cus_cadd a5, a6             // a5 = 114
    cus_cnop
    .option norvc
    add  a2, a0, a5
    sub  a3, a5, a0
    xor  a4, a2, a3
    slli a4, a4, 1
    li   t0, 4
    bne  a0, t0, fail
    li   t0, 114
    bne  a5, t0, fail
    li   t0, 118
    bne  a2, t0, fail
    li   t0, ((118 ^ 110) << 1)
    bne  a4, t0, fail

    // ---- 5: a compressed custom instruction feeds the next ones ----
    li   t5, 5
    li   a0, 1
    li   a1, 1
    .balign 8
    .option rvc
    c.mv a2, a0
    cus_cadd a0, a0             // a0 = 2
    cus_cadd a0, a0             // a0 = 4
    c.mv a1, a0
    cus_cadd a1, a0             // a1 = 8
    cus_cadd a0, a1             // a0 = 12
    .option norvc
    add  a3, a0, a1
    add  a3, a3, a2
    li   t0, 12
    bne  a0, t0, fail
    li   t0, 8
    bne  a1, t0, fail
    li   t0, 21
    bne  a3, t0, fail

    // ---- 6: illegal 16-bit instructions after a 16-bit or a 32-bit instruction ----
    li   t5, 6
    li   a2, 0
    .balign 8
    .option rvc
    c.addi a2, 1
ill_6a:
    C_ILLEGAL
    c.addi a2, 1
    .option norvc
    la   t0, ill_6a
    bne  s9, t0, fail
    li   t5, 7
    .balign 8
    .option rvc
    c.nop
    c.addi a2, 1
ill_6b:
    C_ILLEGAL
    c.addi a2, 1
    .option norvc
    la   t0, ill_6b
    bne  s9, t0, fail
    li   t5, 8
    .balign 8
    addi a2, a2, 1
ill_6c:
    .option rvc
    C_ILLEGAL
    c.addi a2, 1
    cus_cnop
    c.addi a2, 1
    .option norvc
    addi a2, a2, 1
    addi a2, a2, 1
    la   t0, ill_6c
    bne  s9, t0, fail
    li   t5, 9
    li   t0, 3
    bne  s5, t0, fail
    li   t0, 9                  // 2 + 2 + 5 increments: a trap must not lose or repeat one
    bne  a2, t0, fail

    .option pop

pass:
    li   a0, 0
    jal  exit
fail:
    mv   a0, t5
    jal  exit

    .balign 4
trap_handler:
    csrr t3, mcause
    li   t4, 2                  // illegal instruction
    bne  t3, t4, trap_fail
    addi s5, s5, 1
    csrr s9, mepc
    addi t3, s9, 2              // skip the 16-bit illegal instruction
    csrw mepc, t3
    mret
trap_fail:
    li   a0, 100
    jal  exit
