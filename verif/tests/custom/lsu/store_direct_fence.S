# ------------------------------------------------------------------------------
#   Copyright 2026 Thales DIS France SAS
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
#   store_direct_fence.S
#
#   Store -> fence / fence.i ordering around the store buffer direct path (a
#   store sent to the memory in its commit cycle when the commit queue is
#   empty), repeated ITERS times with different alignments and data:
#     4a-4e  sw;fence;lw  sw;fence w,r;lw  sb;fence;lw  sw;fence.i;lw  and the
#            4 KiB alias across a fence
#     4f     self-modifying code, one store on an empty queue then fence.i
#     4g     self-modifying code, two back-to-back stores then fence.i
#   The patched code is executed once before the loop so that its old
#   encoding is in the instruction cache; each round writes a new encoding.
#   A failing check returns a distinct code (tohost = code<<1 | 1).
# ------------------------------------------------------------------------------

#define ITERS 6
#define NOP          0x00000013   /* addi x0, x0, 0   */
#define ADDI_A0_16   0x01050513   /* addi a0, a0, 16  */
#define ADDI_A0_X0   0x00000513   /* addi a0, x0, imm (imm in [31:20]) */

    .macro CHECK got, exp, code
    beq  \got, \exp, 9f
    li   a0, \code
    j    fail
9:
    .endm

    .text
    .globl main
main:
    mv   s9, ra
    la   s0, buf
    la   s1, patched
    li   s2, 0
    li   s3, ITERS
    li   s4, 0x2468ace1
    li   s5, 0x9e3779b9

    # warm the instruction cache with the original encoding (returns 2047)
    jalr ra, 0(s1)
    li   t0, 2047
    CHECK a0, t0, 0x4f

loop:
    # X = buf + i*24 + (i&1)*4
    slli t0, s2, 3
    slli t1, s2, 4
    add  t0, t0, t1
    andi t1, s2, 1
    slli t1, t1, 2
    add  t0, t0, t1
    add  s7, s0, t0             # X
    li   t0, 4096
    add  s8, s7, t0             # X + 4096 (alias)
    not  s6, s4

    # ---- 4a: sw; fence; lw
    fence
    sw   s4, 0(s7)
    fence
    lw   t1, 0(s7)
    CHECK t1, s4, 0x40

    # ---- 4b: sw; fence w,r; lw
    sw   s6, 0(s7)
    fence w, r
    lw   t1, 0(s7)
    CHECK t1, s6, 0x41

    # ---- 4c: sb; fence; lw (partial overlap)
    sb   s4, 2(s7)
    fence
    lw   t1, 0(s7)
    li   t5, 0x00ff0000
    andi t6, s4, 0xff
    slli t6, t6, 16
    not  t5, t5
    and  t5, s6, t5
    or   t5, t5, t6
    CHECK t1, t5, 0x42

    # ---- 4d: sw; fence.i; lw (fence.i keeps the data view too)
    sw   s4, 0(s7)
    fence.i
    lw   t1, 0(s7)
    CHECK t1, s4, 0x43

    # ---- 4e: sw X+4096; fence; lw X; lw X+4096
    sw   s6, 0(s8)
    fence
    lw   t1, 0(s7)
    lw   t2, 0(s8)
    CHECK t1, s4, 0x44
    CHECK t2, s6, 0x45

    # ---- 4f: self-modifying code, a single store on an empty queue
    li   t0, NOP
    sw   t0, 4(s1)
    fence
    addi t3, s2, 1
    slli t4, t3, 20
    ori  t4, t4, ADDI_A0_X0 | 0x13
    sw   t4, 0(s1)              # addi a0, x0, i+1
    fence.i
    jalr ra, 0(s1)
    CHECK a0, t3, 0x46

    # ---- 4g: self-modifying code, two back-to-back stores, no drain
    addi t3, s2, 0x21
    slli t4, t3, 20
    ori  t4, t4, ADDI_A0_X0 | 0x13
    li   t5, ADDI_A0_16
    sw   t4, 0(s1)              # addi a0, x0, i+0x21
    sw   t5, 4(s1)              # addi a0, a0, 16
    fence.i
    jalr ra, 0(s1)
    addi t3, t3, 16
    CHECK a0, t3, 0x47

    add  s4, s4, s5
    addi s2, s2, 1
    bne  s2, s3, loop

    li   a0, 0
fail:
    mv   ra, s9
    ret

    # Rewritten at run time. In .data so it is writable; the target memory
    # map makes it executable as well (as for cache/fence_i_smc.S).
    .data
    .balign 64
patched:
    .word 0x7ff00513            # addi a0, x0, 2047
    .word NOP
    .word 0x00008067            # ret

    .balign 4096
buf:
    .space 8192
