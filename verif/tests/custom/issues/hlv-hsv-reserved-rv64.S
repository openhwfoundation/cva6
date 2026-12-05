# ------------------------------------------------------------------------------
#   Copyright 2026 Thales France
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
# ------------------------------------------------------------------------------
#   hlv-hsv-reserved-rv64.S
#
#   Issue #3463. The hypervisor loads have a fixed rs2 (0: HLV, 1: HLV.xU,
#   3: HLVX) and the hypervisor stores a fixed rd = 0. Any other value is a
#   reserved encoding: illegal instruction (2). Run in M-mode, where the valid
#   forms execute (hgatp and vsatp Bare: the guest address is the physical
#   address).
#     1-5. hlv.b, hlv.wu, hlv.d, hlvx.wu, hsv.d (valid): no trap, right data.
#     6.   hlv.b with rs2 = 2:  mcause 2
#     7.   hlv.w with rs2 = 2:  mcause 2
#     8.   hlv.d with rs2 = 1:  mcause 2
#     9.   hsv.w with rd = 1:   mcause 2
#     10.  hsv.d with rd = 1:   mcause 2
#   The exit code is the number of the failing check.
# ------------------------------------------------------------------------------

    .equ CAUSE_ILLEGAL_INSTRUCTION, 2
    .equ PATTERN,                   0x8877665544332211

# A reserved encoding with rs1 = a1 (x11): must trap with mcause 2.
    .macro RESERVED num, word
    li a0, \num
    la t0, trap_count
    sd zero, 0(t0)
    .word \word
    la t0, trap_count
    ld t0, 0(t0)
    li t1, 1
    bne t0, t1, fail
    .endm

    .section .text
    .option norvc
    .globl main
main:
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    csrw hgatp, zero
    csrw vsatp, zero
    hfence.gvma
    hfence.vvma

    la a1, data
    li t0, PATTERN
    sd t0, 0(a1)
    la t0, trap_count
    sd zero, 0(t0)

    # 1-5. Valid forms.
    li a0, 1
    hlv.b t1, (a1)
    li t2, 0x11
    bne t1, t2, fail
    li a0, 2
    hlv.wu t1, (a1)
    li t2, 0x44332211
    bne t1, t2, fail
    li a0, 3
    hlv.d t1, (a1)
    li t2, PATTERN
    bne t1, t2, fail
    li a0, 4
    hlvx.wu t1, (a1)
    li t2, 0x44332211
    bne t1, t2, fail
    li a0, 5
    addi a2, a1, 8
    hsv.d t2, (a2)
    ld t1, 8(a1)
    bne t1, t2, fail
    la t0, trap_count
    ld t0, 0(t0)
    bnez t0, fail

    # Encodings: funct7 | rs2 | rs1 = x11 | funct3 = 100 | rd | opcode 1110011
    # 6.  hlv.b  (0x30) rs2 = 2, rd = x6
    RESERVED 6,  (0x30 << 25) | (2 << 20) | (11 << 15) | (4 << 12) | (6 << 7) | 0x73
    # 7.  hlv.w  (0x34) rs2 = 2, rd = x6
    RESERVED 7,  (0x34 << 25) | (2 << 20) | (11 << 15) | (4 << 12) | (6 << 7) | 0x73
    # 8.  hlv.d  (0x36) rs2 = 1, rd = x6
    RESERVED 8,  (0x36 << 25) | (1 << 20) | (11 << 15) | (4 << 12) | (6 << 7) | 0x73
    # 9.  hsv.w  (0x35) rs2 = x6, rd = 1
    RESERVED 9,  (0x35 << 25) | (6 << 20) | (11 << 15) | (4 << 12) | (1 << 7) | 0x73
    # 10. hsv.d  (0x37) rs2 = x6, rd = 1
    RESERVED 10, (0x37 << 25) | (6 << 20) | (11 << 15) | (4 << 12) | (1 << 7) | 0x73

    # The reserved stores did not write memory.
    li a0, 11
    ld t1, 0(a1)
    li t2, PATTERN
    bne t1, t2, fail

    li a0, 0
fail:
    tail exit

# a0 = mcause, a1 = mepc (crt.S). Returns the resume address in a0.
    .globl handle_trap
handle_trap:
    li t3, CAUSE_ILLEGAL_INSTRUCTION
    bne a0, t3, unexpected
    csrr t3, mtval
    lw t4, 0(a1)
    # mtval is 0 or the instruction bits (implementation-defined).
    beqz t3, 1f
    slli t3, t3, 32
    srli t3, t3, 32
    slli t4, t4, 32
    srli t4, t4, 32
    bne t3, t4, unexpected
1:  la t3, trap_count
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
data:
    .dword 0
    .dword 0
