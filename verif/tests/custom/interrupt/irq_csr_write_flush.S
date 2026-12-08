# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# ------------------------------------------------------------------------------
#   irq_csr_write_flush.S
#
#   Regression test for CVA6 issues #3175 and #3651.
#
#   The interrupt trap conditions must be evaluated immediately after an
#   explicit write to a CSR they depend on, mip, mie and mideleg included
#   (privileged spec, section 3.1.9). An interrupt the write makes pending
#   and enabled must be taken before the next instruction runs.
#
#   The test runs in M-mode with mstatus.MIE set, on targets with RVS. It
#   uses the supervisor timer interrupt (STI), which M-mode can make pending
#   by writing mip.STIP. Each case does a CSR write that makes STI pending
#   and enabled in M-mode, followed, except in the first case, by a second
#   write that would mask it again:
#     - mie:     STIP already set, csrs mie.STIE     (#3175)
#     - mie_off: csrs mip.STIP, then csrc mie.STIE   (#3175, disabling write)
#     - mip:     csrs mip.STIP, then csrc mip.STIP   (#3651)
#     - mideleg: csrs mip.STIP, then csrs mideleg.STI (#3651)
#   The trap must be taken with mepc on the instruction right after the
#   first write, and none of the a2 increments after it may have run.
#
#   Each case runs with 0 to 3 nops before it, to move the writes inside a
#   fetch block, and the whole sweep runs twice, with a cold and a warm
#   instruction cache.
# ------------------------------------------------------------------------------

#define MIP_STIP      (1 << 5)
#define MSTATUS_MIE_B (1 << 3)
#define CAUSE_STI     5

    .text
    .globl main
main:
    addi sp, sp, -16
#if __riscv_xlen == 64
    sd   ra, 0(sp)
#else
    sw   ra, 0(sp)
#endif
    la   t0, trap_handler
    csrw mtvec, t0
    csrw mideleg, zero
    csrw mie, zero
    li   t0, MIP_STIP
    csrc mip, t0
    li   t0, MSTATUS_MIE_B
    csrs mstatus, t0
    li   a1, MIP_STIP           # STIP, STIE and the STI bit of mideleg
    li   a7, 2                  # sweeps left

# Set up the state before a case: STIE and STIP as given, nothing delegated.
.macro CASE_SETUP stie, stip
    csrw mideleg, zero
    .if \stie
    csrs mie, a1
    .else
    csrc mie, a1
    .endif
    .if \stip
    csrs mip, a1
    .else
    csrc mip, a1
    .endif
    li   a2, 0                  # instructions run after the first write
    li   a6, 0                  # traps taken
.endm

# Check that one STI was taken with mepc on \expected and a2 still zero.
.macro CASE_CHECK expected
    csrc mie, a1
    csrc mip, a1
    csrw mideleg, zero
    li   t0, 1
    bne  a6, t0, fail
    la   t0, \expected
    bne  a3, t0, fail
    bnez a5, fail
    li   t0, 1
    slli t0, t0, __riscv_xlen - 1
    ori  t0, t0, CAUSE_STI
    bne  a4, t0, fail
.endm

.macro TAIL
    addi a2, a2, 1
    addi a2, a2, 1
    addi a2, a2, 1
    addi a2, a2, 1
.endm

.macro CASES pad
    # mie: STI already pending, the write enables it.
    CASE_SETUP 0, 1
    .rept \pad
    nop
    .endr
    csrs mie, a1
mie_next_\pad:
    TAIL
    CASE_CHECK mie_next_\pad

    # mie_off: the mip write makes STI pending, the mie write disables it.
    CASE_SETUP 1, 0
    .rept \pad
    nop
    .endr
    csrs mip, a1
mie_off_next_\pad:
    csrc mie, a1
    TAIL
    CASE_CHECK mie_off_next_\pad

    # mip: the first mip write makes STI pending, the second clears it.
    CASE_SETUP 1, 0
    .rept \pad
    nop
    .endr
    csrs mip, a1
mip_next_\pad:
    csrc mip, a1
    TAIL
    CASE_CHECK mip_next_\pad

    # mideleg: the mip write makes STI pending, the mideleg write delegates
    # it to S-mode, where it cannot trap while the hart is in M-mode.
    CASE_SETUP 1, 0
    .rept \pad
    nop
    .endr
    csrs mip, a1
mideleg_next_\pad:
    csrs mideleg, a1
    TAIL
    CASE_CHECK mideleg_next_\pad
.endm

sweep:
    CASES 0
    CASES 1
    CASES 2
    CASES 3
    addi a7, a7, -1
    bnez a7, sweep

    li   a0, 0
    j    done

fail:
    csrw mie, zero
    li   a0, 1
done:
    li   t0, MSTATUS_MIE_B
    csrc mstatus, t0
#if __riscv_xlen == 64
    ld   ra, 0(sp)
#else
    lw   ra, 0(sp)
#endif
    addi sp, sp, 16
    ret

# Record mepc (a3), mcause (a4) and a2 (a5), count the trap (a6), clear
# STIP and return to the interrupted instruction. An exception fails.
    .align 6
trap_handler:
    csrr a3, mepc
    csrr a4, mcause
    bgez a4, fail
    mv   a5, a2
    addi a6, a6, 1
    csrc mip, a1
    mret
