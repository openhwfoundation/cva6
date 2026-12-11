# ------------------------------------------------------------------------------
#   Copyright 2026 Thales DIS France SAS
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
#
#   Contributors:
#     Yannick Casamatta, Thales - Original Author
# ------------------------------------------------------------------------------
#   fetch_fault_on_predict.S
#
#   A jal whose target faults, reached in the cycle its prediction
#   redirects the fetch.
#
#   The jal is the last instruction before a region that is not executable
#   (locked PMP entry, so that it applies in M-mode): the fetch of the block
#   after the jal faults and is not issued, and nothing is in flight when
#   the jal is predicted. In that cycle the fetch address is the target of
#   the jal, which is not executable either: its fault comes in the cycle
#   of the prediction. The fault must be taken on the target: mcause =
#   instruction access fault, mepc = the target, and nothing after the
#   target may execute.
#
#     1. target inside the region, the next block not executable either:
#        mepc must be the target, not the next block.
#     2. target at the end of the region, the next block executable: the
#        next block must not execute (it sets s0 = 3).
#
#   With an MMU and the translation off, the fetch interface reports the PMP
#   fault through its translation fault path (OBI fetch). Runs in M-mode on
#   RV32 and RV64 with 5 PMP entries at least. mtval is not checked: targets
#   without TvalEn keep it at 0.
# ------------------------------------------------------------------------------

#include "encoding.h"

    .text
    .globl main
main:
    la   t0, trap
    csrw mtvec, t0

    # TOR entries: 0 up to nx1 RWX, 1 nx1..nx1_end locked RW, 2 up to nx2
    # RWX, 3 nx2..nx2_end locked RW, 4 up to the top RWX. nx1 and nx2 are in
    # .data, after all the code.
    la   t0, nx1
    srli t0, t0, 2
    csrw pmpaddr0, t0
    la   t0, nx1_end
    srli t0, t0, 2
    csrw pmpaddr1, t0
    la   t0, nx2
    srli t0, t0, 2
    csrw pmpaddr2, t0
    la   t0, nx2_end
    srli t0, t0, 2
    csrw pmpaddr3, t0
    li   t0, -1
    csrw pmpaddr4, t0
#if __riscv_xlen == 64
    li   t0, 0x0f8b0f8b0f
    csrw pmpcfg0, t0
#else
    li   t0, 0x8b0f8b0f
    csrw pmpcfg0, t0
    li   t0, 0x0f
    csrw pmpcfg1, t0
#endif

    # 1. Target inside the region
    li   s0, 0
    li   s2, 0
    li   s3, 0
    la   s5, after1
    la   t0, stub1
    jr   t0
after1:
    bnez s0, fail                       # nothing of the region ran
    li   t0, CAUSE_FETCH_ACCESS
    bne  s2, t0, fail
    la   t0, nx1_target
    bne  s3, t0, fail                   # mepc: the target

    # 2. Target at the end of the region, followed by executable memory
    li   s0, 0
    li   s2, 0
    li   s3, 0
    la   s5, after2
    la   t0, stub2
    jr   t0
after2:
    bnez s0, fail                       # nothing after the target ran
    li   t0, CAUSE_FETCH_ACCESS
    bne  s2, t0, fail
    la   t0, nx2_last
    bne  s3, t0, fail                   # mepc: the target

    li   a0, 0
    jal  exit

fail:
    li   a0, 1
    jal  exit

    # Returns to s5, in M-mode
    .align 2
trap:
    csrr s2, mcause
    csrr s3, mepc
    csrw mepc, s5
    li   t0, MSTATUS_MPP
    csrs mstatus, t0
    mret

    .data
    .option norvc
    .option norelax
    .align 12
page1:
    .org page1 + 0x1000 - 8
stub1:                                  # one fetch block, then the region
    nop
    jal  x0, nx1_target
nx1:
    li   s0, 1
    .org nx1 + 0x100
nx1_target:
    li   s0, 1
    li   s0, 1
    li   s0, 1
    li   s0, 1
    .org nx1 + 0x1000
nx1_end:
    .org nx1_end + 0x1000 - 8
stub2:
    nop
    jal  x0, nx2_last
nx2:
    li   s0, 2
    .org nx2 + 0x1000 - 8
nx2_last:
    li   s0, 2
    li   s0, 2
nx2_end:
    li   s0, 3
    la   t0, fail
    jr   t0
