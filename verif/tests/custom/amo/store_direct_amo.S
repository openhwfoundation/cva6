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
#   store_direct_amo.S  (requires A)
#
#   Store -> AMO / LR/SC ordering around the store buffer direct path (a store
#   sent to the memory in its commit cycle when the commit queue is empty),
#   repeated ITERS times with different alignments and data:
#     5a  sw; amoadd.w same address; lw
#     5b  sw; amoswap.w same address; lw
#     5c  sw X; sw X+4096; amoadd.w X; lw X; lw X+4096 (alias kept apart)
#     5d  sw; lr.w; sc.w same address; lw (sc result checked only when 0:
#         sc.w may fail spuriously, the loop retries a bounded number of times)
#     5e  sb into the word; amoor.w; lw
#   A failing check returns a distinct code (tohost = code<<1 | 1).
# ------------------------------------------------------------------------------

#define ITERS 6
#define SC_TRIES 16

    .macro CHECK got, exp, code
    beq  \got, \exp, 9f
    li   a0, \code
    j    fail
9:
    .endm

    .text
    .globl main
main:
    la   s0, buf
    li   s2, 0
    li   s3, ITERS
    li   s4, 0x10203041
    li   s5, 0x01010101

loop:
    # X = buf + i*20 + (i&1)*4 (word aligned, X mod 8 alternates)
    slli t0, s2, 4
    slli t1, s2, 2
    add  t0, t0, t1
    andi t1, s2, 1
    slli t1, t1, 2
    add  t0, t0, t1
    add  s7, s0, t0
    li   t0, 4096
    add  s8, s7, t0
    not  s6, s4

    # ---- 5a: sw; amoadd.w; lw
    fence
    sw   s4, 0(s7)
    amoadd.w t1, s5, (s7)
    lw   t2, 0(s7)
    CHECK t1, s4, 0x50
    add  t5, s4, s5
    CHECK t2, t5, 0x51

    # ---- 5b: sw; amoswap.w; lw
    fence
    sw   s6, 0(s7)
    amoswap.w t1, s4, (s7)
    lw   t2, 0(s7)
    CHECK t1, s6, 0x52
    CHECK t2, s4, 0x53

    # ---- 5c: alias X+4096 around an AMO
    fence
    sw   s4, 0(s7)
    sw   s6, 0(s8)
    amoadd.w t1, s5, (s7)
    lw   t2, 0(s7)
    lw   t3, 0(s8)
    CHECK t1, s4, 0x54
    add  t5, s4, s5
    CHECK t2, t5, 0x55
    CHECK t3, s6, 0x56

    # ---- 5d: sw; lr.w; sc.w; lw
    li   t4, SC_TRIES
    fence
    sw   s6, 0(s7)
1:
    lr.w t1, (s7)
    CHECK t1, s6, 0x57
    sc.w t2, s4, (s7)
    beqz t2, 2f
    addi t4, t4, -1
    bnez t4, 1b
    li   a0, 0x58               # sc.w never succeeded
    j    fail
2:
    lw   t3, 0(s7)
    CHECK t3, s4, 0x59

    # ---- 5e: sb; amoor.w; lw
    fence
    sw   s4, 0(s7)
    fence
    sb   s6, 0(s7)
    amoor.w t1, s5, (s7)
    lw   t2, 0(s7)
    andi t5, s6, 0xff
    andi t6, s4, -256
    or   t5, t5, t6
    CHECK t1, t5, 0x5a
    or   t5, t5, s5
    CHECK t2, t5, 0x5b

    add  s4, s4, s5
    slli s5, s5, 1
    addi s2, s2, 1
    bne  s2, s3, loop

    li   a0, 0
fail:
    ret

    .data
    .balign 4096
buf:
    .space 8192
