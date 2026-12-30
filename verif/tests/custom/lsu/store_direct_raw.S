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
#   store_direct_raw.S
#
#   Store -> load ordering around the store buffer direct path (a store sent
#   to the memory in its commit cycle when the commit queue is empty).
#
#   Each case runs back to back, often right after a fence so that the commit
#   queue is empty and the store takes the direct path, and is repeated
#   ITERS times with a different address alignment (X mod 16 = 0, 4, 8, 12)
#   and a different data pattern:
#     1x  same address: sw;lw  sw;sw;lw  sb/sh;lw  sw;sb;sh;lw  sw;lbu/lhu/lh
#     2x  different word: other word of the 8-byte word / of the line, and
#         the 4 KiB alias X+4096 (same [11:0], different word)
#     3x  bursts of stores followed by loads of each, and interleaved
#   No timing assumption: every value is checked against its architectural
#   result. A failing check returns a distinct code (tohost = code<<1 | 1).
# ------------------------------------------------------------------------------

#define ITERS 8

    .macro CHECK got, exp, code
    beq  \got, \exp, 9f
    li   a0, \code
    j    fail
9:
    .endm

    .text
    .globl main
main:
    la   s0, page_a
    li   t0, 4096
    add  s1, s0, t0             # page_b = page_a + 4 KiB
    li   s2, 0                  # iteration
    li   s3, ITERS
    li   s4, 0x13579bdf         # data pattern
    li   s5, 0x9e3779b9         # pattern increment

loop:
    # X = page_a + i*48 + (i&3)*4 : X mod 16 cycles through 0, 4, 8, 12
    slli t0, s2, 5
    slli t1, s2, 4
    add  t0, t0, t1
    andi t1, s2, 3
    slli t1, t1, 2
    add  t0, t0, t1
    add  s7, s0, t0             # X
    add  s8, s1, t0             # X + 4096 (alias)
    xori s10, s7, 8             # Y: other half of the 16-byte line of X
    xori s11, s7, 4             # Z: other word of the 8-byte word of X
    not  s6, s4                 # second pattern

    # ---- 1a: empty queue, sw; lw same address
    fence
    sw   s4, 0(s7)
    lw   t1, 0(s7)
    CHECK t1, s4, 0x10

    # ---- 1b: sw; sw; lw same address, the youngest store wins
    fence
    sw   s4, 0(s7)
    sw   s6, 0(s7)
    lw   t1, 0(s7)
    CHECK t1, s6, 0x11

    # ---- 1c: sw X; sw Z (same 8-byte word); lw X; lw Z
    fence
    sw   s4, 0(s7)
    sw   s6, 0(s11)
    lw   t1, 0(s7)
    lw   t2, 0(s11)
    CHECK t1, s4, 0x12
    CHECK t2, s6, 0x13

    # ---- 1d: sb into a drained word, then lw of the whole word
    sw   s4, 0(s7)
    fence
    andi t3, s2, 3              # byte k
    add  t4, s7, t3
    sb   s6, 0(t4)
    lw   t1, 0(s7)
    slli t3, t3, 3
    li   t5, 0xff
    sll  t5, t5, t3
    andi t6, s6, 0xff
    sll  t6, t6, t3
    not  t5, t5
    and  t5, s4, t5
    or   t5, t5, t6
    CHECK t1, t5, 0x14

    # ---- 1e: sh into a drained word, then lw of the whole word
    sw   s4, 0(s7)
    fence
    andi t3, s2, 1
    slli t3, t3, 1              # halfword offset 0 or 2
    add  t4, s7, t3
    sh   s6, 0(t4)
    lw   t1, 0(s7)
    slli t3, t3, 3
    li   t5, 0xffff
    and  t6, s6, t5
    sll  t5, t5, t3
    sll  t6, t6, t3
    not  t5, t5
    and  t5, s4, t5
    or   t5, t5, t6
    CHECK t1, t5, 0x15

    # ---- 1f: sw; sb; sh; lw on the same word, no drain
    sw   s4, 0(s7)
    sb   s6, 1(s7)
    sh   s6, 2(s7)
    lw   t1, 0(s7)
    andi t5, s4, 0xff
    andi t6, s6, 0xff
    slli t6, t6, 8
    or   t5, t5, t6
    slli t6, s6, 16
    or   t5, t5, t6
    CHECK t1, t5, 0x16

    # ---- 1g: sw; sub-word loads of the word just stored
    fence
    sw   s6, 0(s7)
    lbu  t1, 3(s7)
    lhu  t2, 0(s7)
    lh   a1, 2(s7)
    srli t5, s6, 24
    CHECK t1, t5, 0x17
    slli t5, s6, 16
    srli t5, t5, 16
    CHECK t2, t5, 0x18
    srai t5, s6, 16
    CHECK a1, t5, 0x19

    # ---- 2a: store X, load Y (same line) and Z (same 8-byte word)
    sw   s6, 0(s10)
    sw   s6, 0(s11)
    fence
    sw   s4, 0(s7)
    lw   t1, 0(s10)
    lw   t2, 0(s11)
    CHECK t1, s6, 0x20
    CHECK t2, s6, 0x21

    # ---- 2b: 4 KiB alias, X and X+4096 must never be confused
    sw   s6, 0(s8)
    fence
    sw   s4, 0(s7)
    lw   t1, 0(s8)
    CHECK t1, s6, 0x22
    add  t3, s4, s5
    sw   t3, 0(s8)              # store the alias, load X
    lw   t1, 0(s7)
    CHECK t1, s4, 0x23
    fence
    sw   s6, 0(s7)
    sw   s4, 0(s8)
    lw   t1, 0(s7)
    lw   t2, 0(s8)
    CHECK t1, s6, 0x24
    CHECK t2, s4, 0x25
    fence
    sb   t3, 0(s8)              # byte store to the alias must not merge into X
    lw   t1, 0(s7)
    CHECK t1, s6, 0x26

    # ---- 3a: burst of 8 stores, then a load of each location
    fence
    add  a1, s4, s5
    add  a2, a1, s5
    add  a3, a2, s5
    add  a4, a3, s5
    add  a5, a4, s5
    add  a6, a5, s5
    add  a7, a6, s5
    sw   s4, 0(s7)
    sw   a1, 4(s7)
    sw   a2, 0(s8)
    sw   a3, 8(s7)
    sw   a4, 12(s7)
    sw   a5, 16(s7)
    sw   a6, 4(s8)
    sw   a7, 0(s7)              # overwrites the first one
    lw   t1, 0(s7)
    lw   t2, 4(s7)
    lw   t3, 0(s8)
    lw   t4, 8(s7)
    lw   t5, 12(s7)
    lw   t6, 16(s7)
    lw   a0, 4(s8)
    CHECK t1, a7, 0x30
    CHECK t2, a1, 0x31
    CHECK t3, a2, 0x32
    CHECK t4, a3, 0x33
    CHECK t5, a4, 0x34
    CHECK t6, a5, 0x35
    CHECK a0, a6, 0x36

    # ---- 3b: stores and loads interleaved while the queue fills
    fence
    sw   s6, 0(s7)
    lw   t1, 0(s7)
    sw   s4, 4(s7)
    lw   t2, 4(s7)
    sw   s6, 8(s7)
    lw   t3, 0(s7)
    sw   s4, 0(s8)
    lw   t4, 0(s7)
    sw   s6, 12(s7)
    lw   t5, 0(s8)
    CHECK t1, s6, 0x37
    CHECK t2, s4, 0x38
    CHECK t3, s6, 0x39
    CHECK t4, s6, 0x3a
    CHECK t5, s4, 0x3b

    add  s4, s4, s5
    addi s2, s2, 1
    bne  s2, s3, loop

    li   a0, 0
fail:
    ret

    .data
    .balign 4096
page_a:
    .space 4096
page_b:
    .space 4096
