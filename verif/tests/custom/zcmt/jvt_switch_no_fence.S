#include "riscv_test.h"

RVTEST_RV32M
RVTEST_CODE_BEGIN

    la      t0, trap_handler
    csrw    mtvec, t0

    # Both tables are present before the initial instruction fence.
    la      t0, jvt_table_1
    csrw    0x017, t0
    fence.i
    .2byte  0xa002              # cm.jt 0: table 1 -> table_1_target

    j       failure

table_1_target:
    bnez    s0, failure
    li      s0, 1
    la      t0, jvt_table_2
    csrw    0x017, t0
    .2byte  0xa002              # cm.jt 0 immediately after csrw jvt

    j       failure

table_2_target:
    la      t0, jvt_table_1
    csrw    0x017, t0
    .2byte  0xa082              # cm.jalt 32 immediately after csrw jvt
after_jalt:
    j       failure

jalt_target:
    la      t0, after_jalt
    bne     ra, t0, failure
    li      t0, 1
    la      t1, tohost
    sw      t0, 0(t1)
1:
    j       1b

trap_handler:
failure:
    li      t0, 3
    la      t1, tohost
    sw      t0, 0(t1)
2:
    j       2b

RVTEST_CODE_END

.section .riscv.jvt, "ax"
.align 6
jvt_table_1:
    .word   table_1_target + 1
    .space  124
    .word   jalt_target + 1

.align 6
jvt_table_2:
    .word   table_2_target + 1

.section .data
.align 6
.global tohost
tohost:
    .dword  0

.align 6
.global fromhost
fromhost:
    .dword  0
