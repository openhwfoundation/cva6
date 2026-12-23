# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#   SPDX-License-Identifier: SHL-0.51
#
#   Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
#   (the "License"); you may not use this file except in compliance with the License.
#   You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
#   Unless required by applicable law or agreed to in writing, software, hardware and materials
#   distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
#   CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
#   governing permissions and limitations under the License.
#
#   Contributors:
#     Yannick Casamatta, Thales - Original Author
# ------------------------------------------------------------------------------
#   obi_fetch_flush_redirect.S
#
#   Many redirections of the frontend in a short loop, to give up fetches in
#   flight on the bus (flush sideband of the OBI fetch port, with fetch
#   latency and grant stalls set by the testlist plusargs):
#     1. a branch taken every other iteration (mispredicted often);
#     2. an indirect jump (jalr) to one of four targets in turn (the BTB
#        predicts the previous target);
#     3. a recursion deeper than the return address stack (returns
#        mispredicted once the stack overflows);
#     4. a fence.i every 16 iterations (flush of the frontend).
#   Each path adds its own constant to s0: a fetch given up whose response
#   were consumed (the testbench poisons it) breaks the control flow or the
#   sum. main returns 0 when s0 matches the expected sum.
#
#   Runs on RV32 and RV64.
# ------------------------------------------------------------------------------

#if __riscv_xlen == 64
#define STORE sd
#define LOAD  ld
#define WORD  .dword
#define SZ    8
#else
#define STORE sw
#define LOAD  lw
#define WORD  .word
#define SZ    4
#endif

#define ITER  64
#define DEPTH 5
// 32 * (1 + 2) + 16 * (3 + 5 + 7 + 11) + ITER * (DEPTH + 1) + 4 * 100
#define EXPECTED 1296

    .text
    .globl main
main:
    addi sp, sp, -4 * SZ
    STORE ra, 0(sp)
    STORE s0, 1 * SZ(sp)
    STORE s1, 2 * SZ(sp)
    STORE s2, 3 * SZ(sp)

    li   s0, 0                  # sum
    li   s1, 0                  # iteration
    la   s2, jtab

loop:
    # 1. branch taken every other iteration
    andi t0, s1, 1
    bnez t0, odd
    addi s0, s0, 2
    j    1f
odd:
    addi s0, s0, 1
1:
    # 2. indirect jump to jtab[i & 3]
    andi t0, s1, 3
    slli t0, t0, (SZ / 4) + 1
    add  t0, s2, t0
    LOAD t1, 0(t0)
    jalr ra, 0(t1)

    # 3. recursion deeper than the return address stack
    li   a0, DEPTH
    call rec

    # 4. fence.i every 16 iterations
    andi t0, s1, 15
    bnez t0, 2f
    fence.i
    addi s0, s0, 100
2:
    addi s1, s1, 1
    li   t0, ITER
    blt  s1, t0, loop

    li   t0, EXPECTED
    li   a0, 0
    beq  s0, t0, done
    li   a0, 1
done:
    LOAD ra, 0(sp)
    LOAD s0, 1 * SZ(sp)
    LOAD s1, 2 * SZ(sp)
    LOAD s2, 3 * SZ(sp)
    addi sp, sp, 4 * SZ
    ret

    .align 3
tgt0:
    addi s0, s0, 3
    ret
    .align 3
tgt1:
    addi s0, s0, 5
    ret
    .align 3
tgt2:
    addi s0, s0, 7
    ret
    .align 3
tgt3:
    addi s0, s0, 11
    ret

    # rec(n): s0 += 1, then rec(n - 1) while n > 0
    .align 3
rec:
    addi s0, s0, 1
    beqz a0, 3f
    addi sp, sp, -2 * SZ
    STORE ra, 0(sp)
    addi a0, a0, -1
    call rec
    LOAD ra, 0(sp)
    addi sp, sp, 2 * SZ
3:
    ret

    .data
    .align 3
jtab:
    WORD tgt0, tgt1, tgt2, tgt3
