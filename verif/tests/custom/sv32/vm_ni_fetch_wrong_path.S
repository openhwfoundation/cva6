#=======================================================================
#  Wrong-path fetch to a non-idempotent region
#-----------------------------------------------------------------------
# Test Description:
#
# An instruction fetch must not read a non-idempotent region early or
# speculatively (Privileged ISA, Idempotency PMAs). See issue #3367.
#
# The code runs in user mode under Sv32. The page ni_page is mapped with
# the X permission to the physical page NI_PA, which is in a
# non-idempotent region and outside every execute region. A jal to
# ni_page follows an ecall: the frontend follows the jal at once, but the
# ecall traps, so the jal is on the wrong path. The fetch of ni_page must
# raise an access fault instead of reading NI_PA.
#
# Last, a jal to ni_page is executed: the fetch must trap with an
# instruction access fault, with mtval = ni_page (or 0 without TvalEn).
#
# The target needs Sv32 and a non-idempotent region covering NI_PA, outside
# every execute region (fpga_linux_cv32a6). The assertion
# ni_fetch_never_sent in the fetch block reports a fetch sent to NI_PA.
#
#=======================================================================

#include "macros.h"

#define _MMODE_  "M"

#define NI_PA    0x00001000

// RD = 0, available only after a chain of long divisions
#define SLOW_ZERO(RD)          \
    li   RD, -1               ;\
    li   t2, 3                ;\
    divu RD, RD, t2           ;\
    divu RD, RD, t2           ;\
    divu RD, RD, t2           ;\
    divu RD, RD, t2           ;\
    and  RD, RD, zero         ;

.text
.global _start
.option norvc
.option norelax

_start:
    ALL_MEM_PMP                                                             # PMP permission to all the memory
    la t1,trap_handler                                                      # loads the address of trap handler
    csrw mtvec,t1                                                           # sets the mtvec to trap handler
    li s0, 0                                                                # step of the test

# ----------------LEVEL1 PTE Setup to point to LEVEL0 PTE----------------
    la a1,pgtb_l0
    mv a0, a1
    ori a2, x0, ( PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l1, LEVEL1)

# ----------------LEVEL 0 PTEs: the user code, and ni_page to NI_PA-------
    la a1,vm_en
    mv a0, a1
    ori a2, x0, ( PTE_D | PTE_A | PTE_U | PTE_X | PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l0, LEVEL0)

    li a1, NI_PA
    la a0, ni_page
    ori a2, x0, ( PTE_D | PTE_A | PTE_U | PTE_X | PTE_R | PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l0, LEVEL0)

# ----------------Set the SATP and change the mode-----------------------
    SATP_SETUP_SV32(pgtb_l1)
    la a1,vm_en
    CHANGE_T0_U_MODE(a1)

# ----------------User code----------------------------------------------
.align 12
vm_en:
# Step 0: the ecall traps at once
    ecall
    jal x0, ni_page                                                         # wrong path
step1:
# Step 1: the ecall traps after a chain of divisions
    SLOW_ZERO(s2)
    ecall
    jal x0, ni_page                                                         # wrong path
step2:
# Step 2: the jal is executed, the fetch of ni_page faults
    jal x0, ni_page

# Mapped to NI_PA, never fetched from memory
.align 12
ni_page:
    j ni_page

# ----------------Machine mode-------------------------------------------
.align 2
trap_handler:
    csrr t0, mcause
    beqz s0, check_ecall
    li t1, 1
    beq s0, t1, check_ecall
# Step 2: instruction access fault at ni_page
    li t1, CAUSE_FETCH_ACCESS
    bne t0, t1, test_fail
    csrr t0, mtval
    beqz t0, test_pass                                                      # mtval is 0 without TvalEn
    la t1, ni_page
    bne t0, t1, test_fail
    j test_pass

check_ecall:
    li t1, CAUSE_USER_ECALL
    bne t0, t1, test_fail
    la t1, step1
    beqz s0, 1f
    la t1, step2
1:
    addi s0, s0, 1
    csrw mepc, t1
    mret                                                                    # back to user mode

test_pass:
    li x1, 0
    j exit

test_fail:
    li x1, 1

COREV_VERIF_EXIT_LOGIC

.data
.align 12
    pgtb_l1:
        .zero 4096
    pgtb_l0:
        .zero 4096

.align 4; .global tohost;   tohost:   .dword 0;
.align 4; .global fromhost; fromhost: .dword 0;
