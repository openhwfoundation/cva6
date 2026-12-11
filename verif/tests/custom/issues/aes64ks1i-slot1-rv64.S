# ------------------------------------------------------------------------------
#   Copyright 2026 Thales DIS France SAS
#
# SPDX-License-Identifier: SHL-0.51
#
# Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
# (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
# Unless required by applicable law or agreed to in writing, software, hardware and materials
# distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
# CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.
# ------------------------------------------------------------------------------
#   aes64ks1i-slot1-rv64.S
#
#   aes64ks1i takes its round number from its own encoding in either issue
#   slot (#3297). rs1 = 0x0123456789abcdef, rnum = 5: the result is
#   0x857c264e857c264e. The addi paired with it has rnum = 3 in bits 23:20
#   (result 0x857c2666857c2666 if its bits are used).
#     1. ld t3; addi t0, t3, 3; aes64ks1i a1, t3, 5: both wait for t3 and are
#        released together, aes64ks1i in issue slot 1.
#     2. ld t3; aes64ks1i a2, t3, 5; addi t1, t3, 3: aes64ks1i in slot 0.
#   The pairing comes from the common dependency on the load, not from the
#   fetch alignment. The sequence runs twice, the second time with warm caches.
#   Pass: exit 0. Exit code: number of the failing check.
#   Limits: on a single-issue core the checks only check the result; the test
#   does not observe the issue slot itself.
# ------------------------------------------------------------------------------

    # aes64ks1i rd, rs1, rnum: 0011000 1 rnum[3:0] rs1 001 rd 0010011
    .macro AES64KS1I rd, rs1, rnum
    .word (0x31 << 24) | (\rnum << 20) | (\rs1 << 15) | (1 << 12) | (\rd << 7) | 0x13
    .endm

    .section .text
    .option norvc
    .globl main
main:
    la s0, key
    li s1, 2
    li t6, 0x857c264e857c264e
loop:
    # 1. aes64ks1i in slot 1
    ld t3, 0(s0)
    addi t0, t3, 3
    AES64KS1I 11, 28, 5             # aes64ks1i a1, t3, 5
    bne a1, t6, fail1
    # 2. aes64ks1i in slot 0
    ld t3, 0(s0)
    AES64KS1I 12, 28, 5             # aes64ks1i a2, t3, 5
    addi t1, t3, 3
    bne a2, t6, fail2
    addi s1, s1, -1
    bnez s1, loop
    li a0, 0
    j fin
fail1:
    li a0, 1
    j fin
fail2:
    li a0, 2
fin:
    jal exit

    .section .data
    .balign 8
key:
    .dword 0x0123456789abcdef
