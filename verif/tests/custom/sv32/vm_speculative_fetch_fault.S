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
#  Fetch page fault on a mispredicted path
#-----------------------------------------------------------------------
# Test Description:
#
# A fetch page fault raised on a mispredicted path must not trap, and the
# fetch must resume on the resolved path.
#
# The code runs in user mode under Sv32, identity mapped page by page.
# The page holding far_target has no valid PTE. The branches to it are
# backward, hence predicted taken while the BHT holds no entry for them,
# and they are never taken: the frontend fetches far_target, the
# translation faults, then the branch resolves as mispredicted and the
# fetch resumes on the fall-through path. The branch operand comes from a
# chain of divisions, so the branch resolves after the page table walk and
# the fault reaches the instruction queue. Each loop repeats it while the
# BHT learns not taken. Any trap other than the final ecall fails the test.
#
#=======================================================================

#include "macros.h"

#define _MMODE_  "M"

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
# Keeps the branches below as written: with relaxation, the assembler turns
# a branch to another fragment into a forward beqz over a jal, predicted
# not taken
.option norelax

_start:
    ALL_MEM_PMP                                                             # PMP permission to all the memory
    la t1,trap_handler                                                      # loads the address of trap handler
    csrw mtvec,t1                                                           # sets the mtvec to trap handler

# ----------------LEVEL1 PTE Setup to point to LEVEL0 PTE----------------
    la a1,pgtb_l0
    mv a0, a1
    ori a2, x0, ( PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l1, LEVEL1)

# ----------------LEVEL 0 PTEs: the code pages, not far_target's---------
    la a1,vm_en
    mv a0, a1
    ori a2, x0, ( PTE_D | PTE_A | PTE_U | PTE_X | PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l0, LEVEL0)

    la a1,code_page2
    mv a0, a1                                                               # far_page, between vm_en and code_page2, is not mapped
    ori a2, x0, ( PTE_D | PTE_A | PTE_U | PTE_X | PTE_V )
    PTE_SETUP_RV32(a1, a2, t1, a0, pgtb_l0, LEVEL0)

# ----------------Set the SATP and change the mode-----------------------
    SATP_SETUP_SV32(pgtb_l1)
    la a1,vm_en
    CHANGE_T0_U_MODE(a1)

# ----------------Virtualization Enabled--------------------------------
.align 12
vm_en:
    li x1, 0
    j branches1

# Page with no valid PTE: targets of the mispredicted branches. The
# targets sit at its end, within the reach of the branches of the next
# page (c.bnez reaches 256 bytes back).
.align 12
far_page:
    .org far_page + 0x1000 - 0x20
far_target:
    j far_target
    .org far_page + 0x1000 - 0x10
far_target_c:
    j far_target_c

# Next page, mapped: the branches, backward
.align 12
code_page2:
branches1:
    li s3, 8                                                                # iterations
    li s4, 0                                                                # fall-through count
loop1:
    SLOW_ZERO(s2)
    bnez s2, far_target                                                     # never taken, predicted taken at first
    addi s4, s4, 1
    addi s3, s3, -1
    bnez s3, loop1
    li t1, 8
    bne s4, t1, fail_trap

# Again, with a compressed branch in the upper half of a fetch block
    li a3, 8                                                                # iterations
    li a4, 0                                                                # fall-through count
.option rvc
loop2:
    SLOW_ZERO(a5)                                                           # x8-x15 for c.bnez
    .align 2
    c.nop
    c.bnez a5, far_target_c                                                 # never taken, predicted taken at first
    c.addi a4, 1
    c.addi a3, -1
    bnez a3, loop2
.option norvc
    li t1, 8
    bne a4, t1, fail_trap

    li x1, 0
    ecall                                                                   # end of the user part, back to M mode

fail_trap:
    li x1, 1
    ecall

.align 2
trap_handler:
    csrr t0, mcause
    li  t1, CAUSE_USER_ECALL
    bne t0, t1, test_fail                                                   # any other trap fails the test
    bnez x1, test_fail                                                      # the user part saw a wrong count
    j test_pass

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
