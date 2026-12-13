# Copyright 2026
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0

# FSGNJ, FMIN/FMAX, FEQ/FLT/FLE, FMV.X/FCLASS and FMV.X2F encode the
# operation in rm. CVA6 encodes the FP16ALT variant as rm[2]=1 with
# fmt=10. With any other fmt, rm[2]=1 is reserved and must raise an
# illegal-instruction exception.

.section .text

.globl main
main:
    la t0, trap_count
    sw zero, 0(t0)

reserved_begin:
    # fmt=00 (S)
    .word 0x2020c1d3  # fsgnj, rm=100
    .word 0x2020d1d3  # fsgnj, rm=101
    .word 0x2020e1d3  # fsgnj, rm=110
    .word 0x2820c1d3  # fmin/fmax, rm=100
    .word 0x2820d1d3  # fmin/fmax, rm=101
    .word 0xa020cfd3  # fcmp, rm=100 (Zfa fleq.s)
    .word 0xa020dfd3  # fcmp, rm=101 (Zfa fltq.s)
    .word 0xa020efd3  # fcmp, rm=110
    .word 0xe000cfd3  # fmv.x/fclass, rm=100
    .word 0xe000dfd3  # fmv.x/fclass, rm=101
    .word 0xf00fc1d3  # fmv from x, rm=100
    # fmt=01 (D)
    .word 0x2220c1d3  # fsgnj, rm=100
    .word 0x2220d1d3  # fsgnj, rm=101
    .word 0x2220e1d3  # fsgnj, rm=110
    .word 0x2a20c1d3  # fmin/fmax, rm=100
    .word 0x2a20d1d3  # fmin/fmax, rm=101
    .word 0xa220cfd3  # fcmp, rm=100 (Zfa fleq.d)
    .word 0xa220dfd3  # fcmp, rm=101 (Zfa fltq.d)
    .word 0xa220efd3  # fcmp, rm=110
    .word 0xe200cfd3  # fmv.x/fclass, rm=100
    .word 0xe200dfd3  # fmv.x/fclass, rm=101
    .word 0xf20fc1d3  # fmv from x, rm=100
    # fmt=11
    .word 0x2620c1d3  # fsgnj, rm=100
    .word 0x2620d1d3  # fsgnj, rm=101
    .word 0x2620e1d3  # fsgnj, rm=110
    .word 0x2e20c1d3  # fmin/fmax, rm=100
    .word 0x2e20d1d3  # fmin/fmax, rm=101
    .word 0xa620cfd3  # fcmp, rm=100
    .word 0xa620dfd3  # fcmp, rm=101
    .word 0xa620efd3  # fcmp, rm=110
    .word 0xe600cfd3  # fmv.x/fclass, rm=100
    .word 0xe600dfd3  # fmv.x/fclass, rm=101
    .word 0xf60fc1d3  # fmv from x, rm=100
reserved_end:

    # All 33 encodings above must have trapped, in order.
    la t0, trap_count
    lw t1, 0(t0)
    li t2, 33
    bne t1, t2, failure

    # Legal FP16ALT encodings (fmt=10, rm[2]=1) must not trap.
    # If the probe traps, the configuration has no FP16ALT and the
    # handler skips the controls.
xf16alt_probe:
    .word 0x2420c1d3  # fsgnj.ah
    .word 0x2c20c1d3  # fmin.ah
    .word 0xa420efd3  # feq.ah
    .word 0xe400cfd3  # fmv.x.ah
    .word 0xe400dfd3  # fclass.ah
    .word 0xf40fc1d3  # fmv.ah.x

xf16alt_skip:
    li a0, 0
    ret

failure:
    li a0, 1
    ret


.globl handle_trap
handle_trap:
    # crt.S passes a0 = mcause, a1 = mepc and writes the returned a0
    # to mepc.

    # Only illegal-instruction exceptions are expected.
    li t0, 2
    bne a0, t0, unexpected_trap

    la t0, xf16alt_probe
    beq a1, t0, xf16alt_unavailable

    la t0, reserved_begin
    bltu a1, t0, unexpected_trap
    la t1, reserved_end
    bgeu a1, t1, unexpected_trap

    # The trap must come from the next reserved encoding.
    sub t2, a1, t0
    srli t2, t2, 2
    la t0, trap_count
    lw t1, 0(t0)
    bne t1, t2, unexpected_trap

    addi t1, t1, 1
    sw t1, 0(t0)

    addi a0, a1, 4
    ret

xf16alt_unavailable:
    la a0, xf16alt_skip
    ret

unexpected_trap:
    la a0, failure
    ret


.section .data
.balign 4

trap_count:
    .word 0
