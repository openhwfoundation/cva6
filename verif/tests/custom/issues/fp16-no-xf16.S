# Copyright 2026 National University of Singapore
#
# Licensed under the Solderpad Hardware Licence, Version 2.0.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#
# Contributors:
#   Flavien Solt, National University of Singapore - Original Author
#
# FP16 encodings (fmt=10, or a conversion source of 010) need XF16.
# With XF16ALT alone, fmt=10 only encodes FP16ALT: rm=101, or rm[2]=1
# for the operations that rm selects. Other fmt=10 encodings are
# reserved: the decoder raises illegal-instruction exceptions for them.
# The FPU has no FP16 format then and would never accept them.
#
# The test first runs FP16 words on the wrong path of a taken branch,
# which is cold and so predicted not taken. It then runs one word per
# operation and checks that each traps with mcause 2 and mepc at the
# word, in order. On a target with XF16 no word traps.

#define NWORDS 32

  .text
  .option norvc
  .globl main
main:
  la      t0, trap_count
  sw      zero, 0(t0)
  li      s4, 1

  .macro ROUND pad
  .p2align 3
  .rept \pad
  nop
  .endr
  bnez    s4, 1f
  .word   0x1c208e43  # fmadd.h, rm=rne
  .word   0x04208e53  # fadd.h
  .word   0x44008e53  # fcvt.h.s
  .word   0xf4008e53  # fmv.h.x
1:
  .endm

  ROUND 0
  ROUND 1
  ROUND 2
  ROUND 3

  la      t0, trap_count
  lw      t1, 0(t0)
  bnez    t1, failure

words_begin:
  .word   0x1c208e43  # fmadd.h, rm=rne
  .word   0x1c20fe47  # fmsub.h, rm=dyn
  .word   0x1c209e4b  # fnmsub.h, rm=rtz
  .word   0x1c20ce4f  # fnmadd.h, rm=rmm
  .word   0x04208e53  # fadd.h
  .word   0x0c20fe53  # fsub.h, rm=dyn
  .word   0x1420be53  # fmul.h
  .word   0x1c20ae53  # fdiv.h
  .word   0x5c008e53  # fsqrt.h
  .word   0x24208e53  # fsgnj.h
  .word   0x24209e53  # fsgnjn.h
  .word   0x2420ae53  # fsgnjx.h
  .word   0x2c208e53  # fmin.h
  .word   0x2c209e53  # fmax.h
  .word   0xa4208e53  # fle.h
  .word   0xa4209e53  # flt.h
  .word   0xa420ae53  # feq.h
  .word   0xc4008e53  # fcvt.w.h
  .word   0xc4108e53  # fcvt.wu.h
  .word   0xc4208e53  # fcvt.l.h
  .word   0xc4308e53  # fcvt.lu.h
  .word   0xd4008e53  # fcvt.h.w
  .word   0xd4108e53  # fcvt.h.wu
  .word   0xd4208e53  # fcvt.h.l
  .word   0xd4308e53  # fcvt.h.lu
  .word   0x44008e53  # fcvt.h.s
  .word   0x44108e53  # fcvt.h.d
  .word   0x40208e53  # fcvt.s.h
  .word   0x42208e53  # fcvt.d.h
  .word   0xe4008e53  # fmv.x.h
  .word   0xe4009e53  # fclass.h
  .word   0xf4008e53  # fmv.h.x
words_end:

  # Either every word trapped, in order, or none did (XF16).
  la      t0, trap_count
  lw      t1, 0(t0)
  beqz    t1, success
  li      t2, NWORDS
  bne     t1, t2, failure

success:
  li      a0, 0
  ret

failure:
  li      a0, 1
  ret


  .globl handle_trap
handle_trap:
  # crt.S passes a0 = mcause, a1 = mepc and writes the returned a0
  # to mepc.
  li      t0, 2
  bne     a0, t0, unexpected_trap

  la      t0, words_begin
  bltu    a1, t0, unexpected_trap
  la      t1, words_end
  bgeu    a1, t1, unexpected_trap

  # The trap must come from the next word.
  sub     t2, a1, t0
  srli    t2, t2, 2
  la      t0, trap_count
  lw      t1, 0(t0)
  bne     t1, t2, unexpected_trap

  addi    t1, t1, 1
  sw      t1, 0(t0)

  addi    a0, a1, 4
  ret

unexpected_trap:
  la      a0, failure
  ret


  .section .data
  .balign 4

trap_count:
  .word   0
