# Copyright 2026 Thales DIS France SAS
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Contributors:
#   Yannick Casamatta, Thales - Original Author

# Execute fault under PMP, without an MMU
#
# A 4 KiB region is not executable, the memory around it is. The test
# jumps into it twice:
#   - at its first instruction, the next fetch block being in the region
#     too;
#   - at its last instruction, the next fetch block being executable.
# Each time the fetch must raise an instruction access fault with mepc at
# the target, and nothing of the region may execute. mtval is not checked:
# targets without TvalEn keep it at 0. The test runs in M-mode, where only
# a locked entry applies: the non-executable entry is locked.

#include "encoding.h"

    .text
    .globl main
main:
    la t0, trap
    csrw mtvec, t0

    # TOR only, for the targets without NAPOT. pmpaddr0: up to no_exec (RWX),
    # pmpaddr1: up to no_exec + 4 KiB (RW, no X, locked), pmpaddr2: up to the
    # end of the address space (RWX). no_exec is in .data, placed after all
    # the code by the linker script.
    la t0, no_exec
    srli t0, t0, 2
    csrw pmpaddr0, t0
    la t0, no_exec_end
    srli t0, t0, 2
    csrw pmpaddr1, t0
    li t0, -1
    csrw pmpaddr2, t0
    li t0, 0x0f8b0f
    csrw pmpcfg0, t0

    li s0, 0

    # First instruction of the region
    la s1, no_exec
    la s5, after_first
    jalr s1
    j fail
after_first:
    bnez s0, fail                       # no instruction of the region ran
    li t0, CAUSE_FETCH_ACCESS
    bne s2, t0, fail
    bne s3, s1, fail                    # mepc

    # Last instruction of the region, followed by executable memory
    li s2, 0
    la s1, no_exec_last
    la s5, after_last
    jalr s1
    j fail
after_last:
    bnez s0, fail
    li t0, CAUSE_FETCH_ACCESS
    bne s2, t0, fail
    bne s3, s1, fail                    # mepc

    li a0, 0
    jal exit

fail:
    li a0, 1
    jal exit

    # Returns to s5
    .align 2
trap:
    csrr s2, mcause
    csrr s3, mepc
    csrw mepc, s5
    li t0, MSTATUS_MPP
    csrs mstatus, t0
    mret

    .data
    .option norvc
    .align 12
no_exec:
    li s0, 1
    ret
    .org no_exec + 0x1000 - 4
no_exec_last:
    li s0, 2
no_exec_end:
    ret
