# See LICENSE for license details.

#*****************************************************************************
# rvc-jalr-x5-ras.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3793.
#
# C.JALR expands to jalr x1, 0(rs1). With rs1=x5, rd=x1 and rd!=rs1, the
# return-address stack hint is "pop, then push" (Unprivileged ISA, JALR
# return-address stack hints), the same as the 32-bit form.
#
# Two call sites call A with jal t0 (push). A returns with c.jalr t0, so the
# return target alternates between the two sites. Predicted from the RAS,
# these returns do not mispredict; predicted from the BTB, almost all do.
# The test counts branch mispredicts (HPM event 10) over 2*N returns.

#define N 64

    .text
    .globl main
main:
    mv   a4, ra               # c.jalr t0 overwrites ra
    li   t1, 10
    csrw mhpmevent3, t1
    csrci mcountinhibit, 8
    li   a1, N
    csrr a2, mhpmcounter3
1:
    jal  t0, A
    jal  t0, A
    addi a1, a1, -1
    bnez a1, 1b
    csrr a3, mhpmcounter3
    sub  a3, a3, a2
    mv   ra, a4
    li   t1, N/2
    bgeu a3, t1, fail
    li   a0, 0
    ret
fail:
    li   a0, 1
    ret

    .p2align 2
    .option push
    .option rvc
A:
    c.jalr t0
    .option pop
