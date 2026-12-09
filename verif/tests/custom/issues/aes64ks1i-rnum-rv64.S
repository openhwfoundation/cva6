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
#   aes64ks1i-rnum-rv64.S
#
#   aes64ks1i with a reserved round number is illegal (#3360, #3754).
#     1. rnum = 0xA: no trap.
#     2. rnum = 0xB: illegal instruction (2).
#     3. rnum = 0xF: illegal instruction (2).
#   Pass: exit 0. Exit code: number of the failing check, 20 for a trap other
#   than an illegal instruction.
# ------------------------------------------------------------------------------

    .equ CAUSE_ILLEGAL_INSTRUCTION, 2
    # aes64ks1i rd = x6, rs1 = x7: 0011000 1 rnum[3:0] rs1 001 rd 0010011
    .equ AES64KS1I_BASE, (0x31 << 24) | (7 << 15) | (1 << 12) | (6 << 7) | 0x13

    .macro AES64KS1I num, rnum, traps
    li a0, \num
    la t0, trap_count
    sd zero, 0(t0)
    .word AES64KS1I_BASE | (\rnum << 20)
    la t0, trap_count
    ld t0, 0(t0)
    li t1, \traps
    bne t0, t1, fail
    .endm

    .section .text
    .option norvc
    .globl main
main:
    li t2, 0x0123456789abcdef
    AES64KS1I 1, 0xA, 0
    AES64KS1I 2, 0xB, 1
    AES64KS1I 3, 0xF, 1
    li a0, 0
fail:
    tail exit

# a0 = mcause, a1 = mepc (crt.S). Returns the resume address in a0.
    .globl handle_trap
handle_trap:
    li t3, CAUSE_ILLEGAL_INSTRUCTION
    bne a0, t3, unexpected
    la t3, trap_count
    ld t4, 0(t3)
    addi t4, t4, 1
    sd t4, 0(t3)
    addi a0, a1, 4
    ret

unexpected:
    li a0, 20
    tail exit

    .section .data
    .align 3
trap_count:
    .dword 0
