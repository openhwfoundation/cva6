# Copyright 2026 Marouene Boubakri
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Contributors:
#   Marouene Boubakri - Original Author

# Smepmp: mseccfg, and the accesses of M-mode and S-mode with MML and MMWP

#include "encoding.h"

#define CSR_MSECCFG  0x747
#define MSECCFG_MML  0x1
#define MSECCFG_MMWP 0x2
#define MSECCFG_RLB  0x4

#define CFG(i, v) ((v) << (8 * (i)))
#define TOHOST_RW (PMP_L | PMP_NAPOT | PMP_R | PMP_W)
#define CODE_RX   (PMP_L | PMP_TOR | PMP_R | PMP_X)
#define SHARED_X  (PMP_L | PMP_NAPOT | PMP_W)
#define SHARED_RW (PMP_NAPOT | PMP_W)
#define SU_RW     (PMP_NAPOT | PMP_R | PMP_W)
#define DRAM_RW   (PMP_L | PMP_NAPOT | PMP_R | PMP_W)
#define CFG_CODE  (CFG(0, TOHOST_RW) | CFG(2, CODE_RX))
#define CFG_ALL   (CFG_CODE | CFG(3, SHARED_X) | CFG(4, SHARED_RW) | CFG(5, SU_RW))

#define DRAM_64M_NAPOT 0x207fffff
#define OUT_OF_64M     0x84000000

.macro FAULT cause, insn:vararg
    li s2, 0
    la s5, 1f
    \insn
    j fail
1:
    li t6, \cause
    bne s2, t6, fail
.endm

.macro OK insn:vararg
    la s5, fail
    \insn
.endm

.macro S_RUN entry, cause
    li s2, 0
    la s5, 1f
    li t6, MSTATUS_MPP
    csrc mstatus, t6
    li t6, MSTATUS_MPP & (MSTATUS_MPP >> 1)
    csrs mstatus, t6
    la t6, \entry
    csrw mepc, t6
    mret
1:
    li t6, \cause
    bne s2, t6, fail
.endm

.macro NAPOT_4K csr, sym
    la t0, \sym
    srli t0, t0, PMP_SHIFT + 10
    slli t0, t0, 10
    ori t0, t0, 0x1ff
    csrw \csr, t0
.endm

    .text
    .globl main
main:
    la t0, trap
    csrw mtvec, t0

    # RLB can be set while no entry is locked
    csrr t0, CSR_MSECCFG
    bnez t0, fail
    csrwi CSR_MSECCFG, MSECCFG_RLB
    csrr t0, CSR_MSECCFG
    li t1, MSECCFG_RLB
    bne t0, t1, fail

    NAPOT_4K pmpaddr0, tohost
    la t0, _start_text
    srli t0, t0, PMP_SHIFT
    csrw pmpaddr1, t0
    la t0, _end_text
    srli t0, t0, PMP_SHIFT
    csrw pmpaddr2, t0
    NAPOT_4K pmpaddr3, s_code
    NAPOT_4K pmpaddr4, sh_data
    NAPOT_4K pmpaddr5, su_data
    li t0, CFG_CODE
    csrw pmpcfg0, t0

    # MML is sticky
    csrsi CSR_MSECCFG, MSECCFG_MML
    li t1, MSECCFG_MML | MSECCFG_RLB
    csrr t0, CSR_MSECCFG
    bne t0, t1, fail
    csrci CSR_MSECCFG, MSECCFG_MML
    csrr t0, CSR_MSECCFG
    bne t0, t1, fail

    # RLB allows a locked shared code region
    li t0, CFG_ALL
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t0, t1, fail

    # RLB cannot be set again once an entry is locked
    csrci CSR_MSECCFG, MSECCFG_RLB
    csrsi CSR_MSECCFG, MSECCFG_RLB
    csrr t0, CSR_MSECCFG
    li t1, MSECCFG_MML
    bne t0, t1, fail

    # Locked entries do not change
    csrr t2, pmpaddr2
    csrw pmpaddr2, zero
    csrr t1, pmpaddr2
    bne t1, t2, fail
    li t2, CFG_ALL
    li t0, CFG_ALL & ~CFG(2, PMP_X)
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t1, t2, fail

    # MML refuses executable M-mode only rules and locked shared code regions
    li t0, CFG_ALL | CFG(7, PMP_L | PMP_NAPOT | PMP_R | PMP_X)
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t1, t2, fail
    li t0, CFG_ALL | CFG(7, PMP_L | PMP_NAPOT | PMP_W)
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t1, t2, fail
    li t0, CFG_ALL | CFG(7, PMP_L | PMP_NAPOT | PMP_W | PMP_X)
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t1, t2, fail
    li t0, CFG_ALL | CFG(7, PMP_NAPOT | PMP_R | PMP_W | PMP_X)
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    bne t1, t0, fail
    csrw pmpcfg0, t2

    # M-mode accesses
    la t0, su_data
    FAULT CAUSE_LOAD_ACCESS, ld t1, 0(t0)
    FAULT CAUSE_STORE_ACCESS, sd t1, 0(t0)

    la t0, sh_data
    OK sd t0, 8(t0)
    OK ld t1, 8(t0)
    bne t0, t1, fail

    li s0, 0
    la t0, s_code_m
    OK jalr t0
    li t1, 7
    bne s0, t1, fail
    la t0, s_code
    FAULT CAUSE_LOAD_ACCESS, ld t1, 0(t0)

    la t0, no_rule_data
    OK sd t0, 0(t0)
    OK ld t1, 0(t0)
    bne t0, t1, fail
    la t0, no_rule
    FAULT CAUSE_FETCH_ACCESS, jalr t0

    # S-mode accesses
    S_RUN s_load_sh_data, CAUSE_SUPERVISOR_ECALL
    S_RUN s_store_sh_data, CAUSE_STORE_ACCESS
    S_RUN s_load_su_data, CAUSE_SUPERVISOR_ECALL
    S_RUN s_store_su_data, CAUSE_SUPERVISOR_ECALL
    S_RUN s_load_tohost, CAUSE_LOAD_ACCESS
    S_RUN no_rule, CAUSE_FETCH_ACCESS
    S_RUN fail, CAUSE_FETCH_ACCESS

    # MMWP is sticky and denies M-mode the memory no rule matches
    li t3, OUT_OF_64M
    OK sd t3, 0(t3)
    OK ld t1, 0(t3)
    li t0, DRAM_64M_NAPOT
    csrw pmpaddr6, t0
    li t0, CFG_ALL | CFG(6, DRAM_RW)
    csrw pmpcfg0, t0
    csrsi CSR_MSECCFG, MSECCFG_MMWP
    li t1, MSECCFG_MML | MSECCFG_MMWP
    csrr t0, CSR_MSECCFG
    bne t0, t1, fail
    csrci CSR_MSECCFG, MSECCFG_MMWP
    csrr t0, CSR_MSECCFG
    bne t0, t1, fail
    FAULT CAUSE_LOAD_ACCESS, ld t1, 0(t3)
    FAULT CAUSE_STORE_ACCESS, sd t1, 0(t3)

    li a0, 0
    jal exit

fail:
    li a0, 1
    jal exit

    .align 2
trap:
    csrr s2, mcause
    csrr s3, mepc
    csrw mepc, s5
    li t6, MSTATUS_MPP
    csrs mstatus, t6
    mret

    .data
    .align 12
s_code:
s_load_sh_data:
    la t0, sh_data
    ld t1, 0(t0)
    ecall
s_store_sh_data:
    la t0, sh_data
    sd t1, 0(t0)
    ecall
s_load_su_data:
    la t0, su_data
    ld t1, 0(t0)
    ecall
s_store_su_data:
    la t0, su_data
    sd t1, 8(t0)
    ecall
s_load_tohost:
    la t0, tohost
    ld t1, 0(t0)
    ecall
s_code_m:
    li s0, 7
    ret

    .align 12
sh_data:
    .dword 0x5a5a5a5a5a5a5a5a
    .dword 0

    .align 12
su_data:
    .dword 0xa5a5a5a5a5a5a5a5
    .dword 0

    .align 12
no_rule:
    li s0, 1
    ret
    .align 6
no_rule_data:
    .dword 0
    .align 12
