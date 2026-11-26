# Copyright 2026 Thales DIS France SAS
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Contributors:
#   Yannick Casamatta, Thales - Original Author
#   Ammar Khan - Original code from the sv32 tests

#=======================================================================
#  Custom long instruction crossing into a page without a valid PTE
#-----------------------------------------------------------------------
# Test Description:
#
# Runs in user mode under Sv32. Each case has its own page, identity
# mapped, and the page after it has no valid PTE. A custom instruction
# longer than 32 bits (long_instr.h) is placed at the end of the page:
#   - cases 1, 2: a 48-bit instruction with its first 2 or 4 bytes on the
#     mapped page;
#   - cases 3 to 5, with LONG_INSTR_WIDTH = 64: a 64-bit instruction with
#     its first 2, 4 or 6 bytes on the mapped page.
# Each must raise an instruction page fault with mepc on the instruction
# itself: none of its bytes executes.
#   - case 6: a 48-bit instruction ending exactly at the end of the page
#     executes, the fault being on the instruction after it, on the next
#     page.
# Any other trap, or a wrong mepc, fails.
#
#=======================================================================

#include "macros.h"
#include "long_instr.h"

#ifndef LONG_INSTR_WIDTH
#define LONG_INSTR_WIDTH 48
#endif

#define _MMODE_  "M"

# Maps the code page PAGE, user executable
#define MAP_PAGE(PAGE)                                                  \
    la a1, PAGE;                                                        \
    mv a0, a1;                                                          \
    ori a2, x0, ( PTE_D | PTE_A | PTE_U | PTE_X | PTE_V );             \
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l0, LEVEL0)

# Case N: enter user mode at ENTRY, the fault expected at MEPC.
# CHANGE_T0_U_MODE uses t0 and t1: the entry goes through s5.
#define RUN_CASE(N, ENTRY, MEPC)                                        \
    li s0, N;                                                           \
    la s1, MEPC;                                                        \
    la s5, ENTRY;                                                       \
    la s4, 99f;                                                         \
    CHANGE_T0_U_MODE(s5);                                               \
99:

# A page of its own for a case: LEN bytes of the page end are the start of
# the instruction INSTR, entered through a jump at the page start
#define CASE_PAGE(PAGE, LABEL, LEN, INSTR)                              \
    .align 12;                                                          \
PAGE:                                                                   \
    j LABEL;                                                            \
    .org PAGE + 0x1000 - (LEN);                                         \
LABEL:                                                                  \
    INSTR

.text
.global _start
.option rvc
.option norelax

_start:
    ALL_MEM_PMP
    la t1, trap_handler
    csrw mtvec, t1

    la a1, pgtb_l0
    mv a0, a1
    ori a2, x0, ( PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l1, LEVEL1)

    MAP_PAGE(page1)
    MAP_PAGE(page2)
    MAP_PAGE(page6)
#if LONG_INSTR_WIDTH >= 64
    MAP_PAGE(page3)
    MAP_PAGE(page4)
    MAP_PAGE(page5)
#endif

    SATP_SETUP_SV32(pgtb_l1)

    # s0: case, s1: expected mepc, s2: faults taken, s3: written by case 6,
    # s4: where the trap handler resumes
    li s2, 0
    li s3, 0

    RUN_CASE(1, page1, case1)
    RUN_CASE(2, page2, case2)
#if LONG_INSTR_WIDTH >= 64
    RUN_CASE(3, page3, case3)
    RUN_CASE(4, page4, case4)
    RUN_CASE(5, page5, case5)
#endif
    RUN_CASE(6, page6, case6_next)

    li t0, 0x6060606
    bne s3, t0, test_fail
#if LONG_INSTR_WIDTH >= 64
    li t0, 6
#else
    li t0, 3
#endif
    bne s2, t0, test_fail
    j test_pass

# Instruction page fault with mepc == s1: resume in M mode at s4
.align 2
trap_handler:
    csrr t0, mcause
    li t1, CAUSE_FETCH_PAGE_FAULT
    bne t0, t1, test_fail
    csrr t0, mepc
    bne t0, s1, test_fail
    addi s2, s2, 1
    li t1, MSTATUS_MPP
    csrs mstatus, t1
    csrw mepc, s4
    mret

test_pass:
    li x1, 0
    j exit

test_fail:
    li x1, 1

COREV_VERIF_EXIT_LOGIC

# Each case page is followed by a page without a valid PTE
CASE_PAGE(page1, case1, 2, LI32_48(19, 0x1111))
.align 12
    .zero 4
CASE_PAGE(page2, case2, 4, LI32_48(19, 0x2222))
.align 12
    .zero 4
#if LONG_INSTR_WIDTH >= 64
CASE_PAGE(page3, case3, 2, ADDI32_64(19, 0, 0x3333))
.align 12
    .zero 4
CASE_PAGE(page4, case4, 4, ADDI32_64(19, 0, 0x4444))
.align 12
    .zero 4
CASE_PAGE(page5, case5, 6, ADDI32_64(19, 0, 0x5555))
.align 12
    .zero 4
#endif
# Case 6: the long instruction ends at the page end and executes
CASE_PAGE(page6, case6, 6, LI32_48(19, 0x6060606))
case6_next:
    .zero 4

.data
.align 12
    pgtb_l1:
        .zero 4096
    pgtb_l0:
        .zero 4096

.align 4; .global tohost;   tohost:   .dword 0;
.align 4; .global fromhost; fromhost: .dword 0;
