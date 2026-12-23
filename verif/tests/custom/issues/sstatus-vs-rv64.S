# See LICENSE for license details.

#*****************************************************************************
# sstatus-vs-rv64.S
#-----------------------------------------------------------------------------
#
# Regression for issue #3772.
#
# sstatus is a view of mstatus, and VS (bits 10:9) is one of its fields
# (Privileged ISA, Supervisor Status Register). With the V extension, a read
# of sstatus returns mstatus.VS and a write of sstatus.VS writes mstatus.VS.
# Without V, VS is read-only zero in both.
#
#   1. mstatus.VS = Dirty: sstatus.VS must read Dirty (0 without V).
#   2. sstatus.VS = Initial: mstatus.VS must read Initial (0 without V).

    .text
    .globl main
main:
    # t3 = VS field mask if misa.V, else 0
    csrr t0, misa
    srli t0, t0, 21
    andi t0, t0, 1
    li   t3, 0x600
    bnez t0, 1f
    li   t3, 0
1:
    # 1. mstatus.VS = Dirty, read sstatus
    li   t0, 0x600
    csrs mstatus, t0
    csrr t1, sstatus
    and  t1, t1, t0
    bne  t1, t3, fail

    # 2. sstatus.VS = Initial, read mstatus
    csrc sstatus, t0
    li   t2, 0x200
    csrs sstatus, t2
    csrr t1, mstatus
    and  t1, t1, t0
    and  t2, t2, t3
    bne  t1, t2, fail

    li   a0, 0
    ret
fail:
    li   a0, 1
    ret
