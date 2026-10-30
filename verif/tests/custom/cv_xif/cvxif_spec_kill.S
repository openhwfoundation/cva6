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
// Speculation and kill test of the CV-X-IF. Some coprocessor instructions are architecturally
// NOT executed. They are on the wrong path of a branch, or younger than an instruction that
// traps. They must not change the coprocessor state (ACC) nor any register.
// A CV-X-IF compliant processor kills them (commit_kill = 1) or never issues them. If it commits
// them, the stateful coprocessor applies them and the checks fail.
// The test also checks two more cases:
//   - Long coprocessor instructions are still in flight when a trap flushes the core. Their
//     results must not corrupt the instructions executed after the trap, which reuse the same
//     transaction ids.
//   - A coprocessor instruction is younger than a fence. CVA6 flushes the pipeline when the fence
//     commits. The instruction is squashed, then replayed. It must be applied once.
// Exit code = number of the first failing check (0 = pass).

#include "cvxif_macros.h"

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

  .globl main
main:
    li a0, 100
    cus_acc_set a0              // ACC = 100
    cus_acc_get a1
    CHECK(1, a1, 100)
    li s0, 5

    // ---- 1. branch resolved late, wrong path on the fall-through
    li s1, 0
    li a2, 1
    cus_mul_long t0, a2, a2     // t0 = 1 after 16 cycles
    bnez t0, 1f                 // taken
    li a3, 1000
    cus_acc_add s1, a3          // WRONG PATH
1:
    cus_acc_get a4
    CHECK(2, a4, 100)
    CHECK(3, s1, 0)

    // ---- 2. loop, last iteration mispredicted
    li s2, 4
    li a5, 0
2:
    addi s2, s2, -1
    cus_acc_add a5, s0          // executed 4 times: ACC = 120
    bnez s2, 2b
    cus_acc_get a6
    CHECK(4, a6, 120)

    // ---- 3. coprocessor instructions younger than an ECALL (trap at commit)
    //         handle_trap resumes at the label stored in s11
    la s11, 3f
    li s3, 0
    ecall
    cus_acc_add s3, s0          // WRONG PATH: younger than the ecall
    cus_acc_set s0              // WRONG PATH
    cus_acc_add s3, s0          // WRONG PATH
3:
    cus_acc_get a7
    CHECK(5, a7, 120)
    CHECK(6, s3, 0)

    // ---- 4. younger than an ILLEGAL instruction
    la s11, 4f
    li s4, 0
    .word 0x00000000            // illegal instruction
    cus_acc_add s4, s0          // WRONG PATH
    cus_macc_long s4, s0, s0    // WRONG PATH (stateful + long)
4:
    cus_acc_get a7
    CHECK(7, a7, 120)
    CHECK(8, s4, 0)

    // ---- 5. younger than a MISALIGNED LOAD (exception raised in the LSU)
    la s11, 5f
    la t3, buf
    addi t3, t3, 1
    li s5, 0
    lw t4, 0(t3)                // misaligned -> load address misaligned trap
    cus_acc_add s5, s0          // WRONG PATH
    cus_acc_set s5              // WRONG PATH
5:
    cus_acc_get a7
    CHECK(9, a7, 120)
    CHECK(10, s5, 0)

    // ---- 6. long coprocessor instructions still in flight at the trap flush. Their stale results
    //         must not be taken for the instructions issued after the trap, which reuse the ids.
    la s11, 6f
    li a2, 7
    li a3, 63
    ecall
    cus_wait s6, a2, a3         // WRONG PATH, 64 cycles: result would arrive long after the flush
    cus_mul_long s7, a2, a2     // WRONG PATH, 16 cycles
    cus_wait s8, a2, a3         // WRONG PATH
6:
    li s6, 0
    li s7, 0
    li s8, 0
    li t1, 11
    li t2, 0
    // Many short instructions on every FU. All transaction ids get reused while the wrong-path
    // long results come back.
    .rept 24
    addi t2, t2, 1
    add  s6, s6, t1
    .endr
    mul  s7, t1, t1
    cus_add s8, t1, t1          // a legitimate coprocessor instruction after the flush
    li a2, 0
    li a3, 40
    cus_wait s9, a2, a3         // and a long one (40 cycles) to cover the stale-result window
    .rept 24
    addi t2, t2, 1
    .endr
    CHECK(11, t2, 48)
    CHECK(12, s6, 264)
    CHECK(13, s7, 121)
    CHECK(14, s8, 22)
    CHECK(15, s9, 0)
    cus_acc_get a7
    CHECK(16, a7, 120)

    // ---- 7. younger than a FENCE. CVA6 flushes the pipeline when a fence commits, and replays
    //         the younger instructions. The fence waits behind a long coprocessor instruction,
    //         and the cus_acc_add issues meanwhile. This first issue is squashed. The replay must
    //         apply it once.
    li a2, 3
    cus_mul_long t0, a2, a2     // 16 cycles: keeps the fence away from the head
    fence
    cus_acc_add s10, s0         // issued, squashed by the fence flush, replayed: ACC = 125
    cus_acc_get a7
    CHECK(17, s10, 125)
    CHECK(18, a7, 125)

pass:
    li a0, 0
    jal exit
fail:
    mv a0, t5
    jal exit

// Trap handler, called by crt.S trap_entry with a0 = mcause and a1 = mepc. It resumes at s11.
// crt.S restores all registers except a0, which returns the new mepc.
  .globl handle_trap
handle_trap:
    mv a0, s11
    ret

.data
  .align 3
buf: .word 0x11223344, 0x55667788
