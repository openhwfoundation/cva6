// Copyright 2026 Thales France
// SPDX-License-Identifier: SHL-0.51
//
// Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
// (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
// Unless required by applicable law or agreed to in writing, software, hardware and materials
// distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
// governing permissions and limitations under the License.
//
// Contributors:
//   Téo Biton, Thales - Original Author
//
//   Definitions shared by the Sstc tests (riscv-tests p environment): CSR
//   numbers missing from the environment's encoding.h, XLEN helpers, and
//   macros to program the comparators, poll a pending bit and enter a lower
//   mode.  Include it after riscv_test.h and test_macros.h.
//
//   Register conventions of the tests:
//     gp (TESTNUM)  number of the check in progress, written to tohost on
//                   failure
//     s8            cause of the last exception the M-mode handler skipped,
//                   -1 (NO_TRAP) when none
//     s10, s7       mcause and mstatus of the ecall that ended a lower-mode
//                   body
//     s11           M-mode address where execution resumes after that ecall
//     s6, s5, s4    S/VS-mode timer interrupt count, last scause, sip read
//                   in the handler
//   The handlers only use t0 and t1: code that can trap keeps no live value
//   in them.  The macros below use t0-t4, a0 and a1, and the local labels
//   90-99.
// ------------------------------------------------------------------------------

#ifndef SSTC_H
#define SSTC_H

// ------------------------------------------------------------------------------
// XLEN
// ------------------------------------------------------------------------------

#if __riscv_xlen == 64
#define RVTEST_RVXM RVTEST_RV64M
#define LREG ld
#define REGBYTES 8
#define XWORD .dword
#else
#define RVTEST_RVXM RVTEST_RV32M
#define LREG lw
#define REGBYTES 4
#define XWORD .word
#endif

// ------------------------------------------------------------------------------
// CSRs and fields
// ------------------------------------------------------------------------------

#ifndef CSR_STIMECMP
#define CSR_STIMECMP 0x14d
#endif
#ifndef CSR_STIMECMPH
#define CSR_STIMECMPH 0x15d
#endif
#ifndef CSR_VSTIMECMP
#define CSR_VSTIMECMP 0x24d
#endif
#ifndef CSR_VSTIMECMPH
#define CSR_VSTIMECMPH 0x25d
#endif
#ifndef CSR_MENVCFG
#define CSR_MENVCFG 0x30a
#endif
#ifndef CSR_MENVCFGH
#define CSR_MENVCFGH 0x31a
#endif
#ifndef CSR_HENVCFG
#define CSR_HENVCFG 0x60a
#endif
#ifndef CSR_HENVCFGH
#define CSR_HENVCFGH 0x61a
#endif

// STCE is bit 63 of menvcfg/henvcfg, that is menvcfgh[31]/henvcfgh[31] on
// RV32: the most significant bit of the CSR that holds it in both cases.
#if __riscv_xlen == 64
#define CSR_MENVCFG_STCE CSR_MENVCFG
#define CSR_HENVCFG_STCE CSR_HENVCFG
#else
#define CSR_MENVCFG_STCE CSR_MENVCFGH
#define CSR_HENVCFG_STCE CSR_HENVCFGH
#endif
#define STCE_BIT (__riscv_xlen - 1)

#define MCOUNTEREN_TM 2
#define MSTATUS_MPV_BIT 39  // RV64
#define HSTATUS_SPV (1 << 7)
#define MIP_VSTIP_BIT (1 << 6)

#define NO_TRAP (-1)
#define ILL 2   // illegal instruction
#define VIRT 22 // virtual instruction
#define CAUSE_VS_ECALL 10
// Supervisor timer interrupt, as S-mode sees it and as VS-mode sees a VS
// timer interrupt delegated through hideleg.
#define S_TIMER_IRQ ((1 << (__riscv_xlen - 1)) | 5)

// CLINT mtime of the CVA6 TestHarness: the `time` the comparators use.
#ifndef CLINT_MTIME
#define CLINT_MTIME 0x0200bff8
#endif

// A comparison change is visible in STIP/VSTIP "eventually": poll.
#ifndef WAIT_LOOPS
#define WAIT_LOOPS 20000
#endif
// Polls used to check that something does not happen.
#ifndef SETTLE_LOOPS
#define SETTLE_LOOPS 1000
#endif

// ------------------------------------------------------------------------------
// Enables
// ------------------------------------------------------------------------------

#define MENVCFG_STCE_SET \
  li t0, 1; slli t0, t0, STCE_BIT; csrs CSR_MENVCFG_STCE, t0
#define MENVCFG_STCE_CLR \
  li t0, 1; slli t0, t0, STCE_BIT; csrc CSR_MENVCFG_STCE, t0
#define MENVCFG_STCE_READ(rd) \
  csrr rd, CSR_MENVCFG_STCE; srli rd, rd, STCE_BIT
#define HENVCFG_STCE_SET \
  li t0, 1; slli t0, t0, STCE_BIT; csrs CSR_HENVCFG_STCE, t0
#define HENVCFG_STCE_CLR \
  li t0, 1; slli t0, t0, STCE_BIT; csrc CSR_HENVCFG_STCE, t0
#define HENVCFG_STCE_READ(rd) \
  csrr rd, CSR_HENVCFG_STCE; srli rd, rd, STCE_BIT

// ------------------------------------------------------------------------------
// Comparators.  `lo` and `hi` name the CSR pair (stimecmp/stimecmph or
// vstimecmp/vstimecmph); `hi` is ignored on RV64.  From VS-mode,
// stimecmp(h) are vstimecmp(h).
// ------------------------------------------------------------------------------

#if __riscv_xlen == 64

#define TIMECMP_SET_NEVER(lo, hi) li t0, -1; csrw lo, t0
#define TIMECMP_SET_ZERO(lo, hi) csrw lo, zero
// timecmp = mtime + delta (0 <= delta < 2^31)
#define TIMECMP_SET_MTIME_PLUS(lo, hi, delta) \
  li t0, CLINT_MTIME; ld a0, 0(t0); li t1, delta; add a0, a0, t1; csrw lo, a0

#else

#define TIMECMP_SET_NEVER(lo, hi) li t0, -1; csrw lo, t0; csrw hi, t0
#define TIMECMP_SET_ZERO(lo, hi) csrw hi, zero; csrw lo, zero
// Low half to all ones first, so that no intermediate value is in the past
// (the sequence of the Sstc specification).
#define TIMECMP_SET_MTIME_PLUS(lo, hi, delta)          \
  li t0, CLINT_MTIME;                                  \
90: lw a1, 4(t0); lw a0, 0(t0); lw t1, 4(t0);          \
  bne a1, t1, 90b;                                     \
  li t1, delta; add t1, a0, t1; sltu t2, t1, a0;       \
  add a1, a1, t2; mv a0, t1;                           \
  li t2, -1; csrw lo, t2; csrw hi, a1; csrw lo, a0

#endif

// ------------------------------------------------------------------------------
// Polling.  WAIT_*: the bit reaches the state within WAIT_LOOPS reads, or the
// test fails.  STAYS_*: the bit keeps the state for SETTLE_LOOPS reads.
// ------------------------------------------------------------------------------

#define WAIT_CSR_SET(csr, mask)                          \
  li t2, WAIT_LOOPS; li t3, mask;                        \
91: csrr t4, csr; and t4, t4, t3; bnez t4, 92f;          \
  addi t2, t2, -1; bnez t2, 91b; j fail;                 \
92:
#define WAIT_CSR_CLR(csr, mask)                          \
  li t2, WAIT_LOOPS; li t3, mask;                        \
91: csrr t4, csr; and t4, t4, t3; beqz t4, 92f;          \
  addi t2, t2, -1; bnez t2, 91b; j fail;                 \
92:
#define STAYS_CSR_SET(csr, mask)                         \
  li t2, SETTLE_LOOPS; li t3, mask;                      \
93: csrr t4, csr; and t4, t4, t3; bnez t4, 94f; j fail;  \
94: addi t2, t2, -1; bnez t2, 93b
#define STAYS_CSR_CLR(csr, mask)                         \
  li t2, SETTLE_LOOPS; li t3, mask;                      \
93: csrr t4, csr; and t4, t4, t3; beqz t4, 94f; j fail;  \
94: addi t2, t2, -1; bnez t2, 93b

// The S/VS-mode handler has run at least once within WAIT_LOOPS polls.
#define WAIT_IRQ                                         \
  li t2, WAIT_LOOPS;                                     \
95: bnez s6, 96f; addi t2, t2, -1; bnez t2, 95b; j fail; \
96:
// No S/VS-mode timer interrupt for SETTLE_LOOPS polls.
#define NO_IRQ                                           \
  li t2, SETTLE_LOOPS;                                   \
95: beqz s6, 96f; j fail;                                \
96: addi t2, t2, -1; bnez t2, 95b

// Probe: run `insn`, which the M-mode handler skips if it traps; s8 then
// holds the cause, else NO_TRAP.
#define PROBE(...) li s8, NO_TRAP; __VA_ARGS__

// ------------------------------------------------------------------------------
// Lower modes.  ENTER_LOWER(mpp, mpv, target, resume) does an mret to `target`
// in mode (mstatus.MPP=mpp, MPV=mpv); the ecall that ends the body resumes
// M-mode at `resume`.  mpp and mpv are registers (mpv is ignored on RV32).
// ------------------------------------------------------------------------------

#if __riscv_xlen == 64
#define SET_MPV_FROM(rmpv)                               \
  li t0, 1; slli t0, t0, MSTATUS_MPV_BIT; csrc mstatus, t0; \
  beqz rmpv, 97f; csrs mstatus, t0; 97:
#else
#define SET_MPV_FROM(rmpv)
#endif

#define ENTER_LOWER(rmpp, rmpv, target, resume)          \
  la s11, resume; la t0, target; csrw mepc, t0;          \
  li t0, MSTATUS_MPP; csrc mstatus, t0;                  \
  slli t0, rmpp, 11; csrs mstatus, t0;                   \
  SET_MPV_FROM(rmpv);                                    \
  mret

// ------------------------------------------------------------------------------
// M-mode trap handler (install with `la t0, sstc_mtvec; csrw mtvec, t0`).
//   - ecall from U/VU (8), S/HS (9) or VS (10): the body is over.  s10 =
//     mcause, s7 = mstatus, then mret to s11 in M-mode with MPV=0.
//   - other exception: s8 = mcause and the (4-byte) instruction is skipped,
//     in the mode that trapped.
//   - interrupt: the tests never take one in M-mode: fail.
// ------------------------------------------------------------------------------

#if __riscv_xlen == 64
#define CLEAR_MPV li t1, 1; slli t1, t1, MSTATUS_MPV_BIT; csrc mstatus, t1
#else
#define CLEAR_MPV
#endif

// The handlers must be 4-byte aligned for mtvec/stvec/vstvec.  GAS only
// emits R_RISCV_ALIGN for .align under RVC (with .option norvc the linker is
// not told to re-pad after relaxing code); temporarily enable RVC around the
// alignment directive so the alignment survives linker relaxation, and keep
// the handler instructions themselves uncompressed.
#define SSTC_MTVEC_HANDLER                               \
  .option push;                                          \
  .option rvc;                                           \
  .align 2;                                              \
  .option pop;                                           \
sstc_mtvec:                                              \
  csrr t0, mcause;                                       \
  bgez t0, 98f;                                          \
  j fail;                                                \
98: li t1, CAUSE_USER_ECALL; beq t0, t1, 99f;            \
  li t1, CAUSE_SUPERVISOR_ECALL; beq t0, t1, 99f;        \
  li t1, CAUSE_VS_ECALL; beq t0, t1, 99f;                \
  mv s8, t0;                                             \
  csrr t1, mepc; addi t1, t1, 4; csrw mepc, t1;          \
  mret;                                                  \
99: mv s10, t0;                                          \
  csrr s7, mstatus;                                      \
  li t1, MSTATUS_MPP; csrs mstatus, t1;                  \
  CLEAR_MPV;                                             \
  csrw mepc, s11;                                        \
  mret

// S-mode (stvec) or VS-mode (vstvec) handler for the timer interrupt: counts
// it in s6, keeps scause in s5 and sip in s4, then moves the comparator to
// the far future (in VS-mode this writes vstimecmp) so that it stops pending.
#define SSTC_STVEC_HANDLER                               \
  .option push;                                          \
  .option rvc;                                           \
  .align 2;                                              \
  .option pop;                                           \
sstc_stvec:                                              \
  addi s6, s6, 1;                                        \
  csrr s5, scause;                                       \
  csrr s4, sip;                                          \
  TIMECMP_SET_NEVER(CSR_STIMECMP, CSR_STIMECMPH);        \
  sret

#endif
