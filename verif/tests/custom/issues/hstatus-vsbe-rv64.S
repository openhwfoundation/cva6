# SPDX-License-Identifier: Apache-2.0
# SUCCESS(a0=0) iff hstatus.VSBE (bit 5) is not writable independently of mstatus.MBE
# (bit 37): CVA6 has one data byte order, selected by MBE, so VS-mode accesses use
# it and VSBE reads as MBE. Without big endian support both read as 0.
# a0 = 1: VSBE reads 1 although MBE is 0
# a0 = 2: VSBE does not follow MBE
  .section .text
  .option norvc
  .globl main
main:
  li a0, 0
  li t0, 0x20               # hstatus.VSBE
  li t1, 0x2000000000       # mstatus.MBE

  csrc mstatus, t1
  csrs hstatus, t0
  csrr t2, hstatus
  and t2, t2, t0
  bnez t2, bad1

  csrs mstatus, t1
  csrr t3, mstatus
  and t3, t3, t1            # MBE (0 without big endian support)
  srli t3, t3, 32           # MBE is bit 37, VSBE bit 5
  csrr t2, hstatus
  and t2, t2, t0
  bne t2, t3, bad2
  csrc mstatus, t1
  csrr t2, hstatus
  and t2, t2, t0
  bnez t2, bad2
  j fin
bad1:
  li a0, 1
  j fin
bad2:
  li a0, 2
fin:
  csrc mstatus, t1
  jal exit
