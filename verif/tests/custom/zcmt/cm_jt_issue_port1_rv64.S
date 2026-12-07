#include "riscv_test.h"

// cm.jt and cm.jalt issued on issue port 1 of a superscalar core.
// The mul waits for the div result, so it takes port 0 and the table
// jump after it is issued on port 1 in the same cycle. Each table jump
// must reach L_jt / L_jalt: s1 counts the fall-through instructions
// and must stay 0.

RVTEST_RV64M
RVTEST_CODE_BEGIN

    la t0, trap_handler
    csrw mtvec, t0

    la t0, __jvt_base$
    la a1, L_jt
    sd a1, 0(t0)            // cm.jt 0
    la a1, L_jalt
    sd a1, 256(t0)          // cm.jalt 32
    csrw jvt, t0
    fence.i

    li s1, 0
    li s2, 3
    li s3, 1000

    li s4, 20
loop_jt:
    div a0, s3, s2
    mul a1, a0, s2
    cm.jt 0
    addi s1, s1, 1          // must not execute
    nop
L_jt:
    addi s4, s4, -1
    bnez s4, loop_jt

    li s4, 20
loop_jalt:
    div a0, s3, s2
    mul a1, a0, s2
    cm.jalt 32
    addi s1, s1, 1          // must not execute
    nop
L_jalt:
    addi s4, s4, -1
    bnez s4, loop_jalt

    bnez s1, failure
    j success

trap_handler:
    la     t0, failure
    jalr   x0, 0(t0)

// jump to this label to signal that the test failed
failure:
    li x1, 1
	slli x1, x1, 1
	addi x1, x1, 1
	sw x1, tohost, t5
	self_loop_2: j self_loop_2

// jump to this label to signal that the test passed
success:
    li x1, 0
	slli x1, x1, 1
	addi x1, x1, 1
	sw x1, tohost, t5
	self_loop: j self_loop

RVTEST_CODE_END

.data

RVTEST_DATA_BEGIN

// Jump Vector Table, filled at run time
.section .riscv.jvt, "aw"
.balign 64
__jvt_base$:
    .fill 33, 8, 0

RVTEST_DATA_END
