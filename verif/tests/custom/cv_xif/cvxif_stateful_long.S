// Copyright 2026 Thales DIS France SAS
//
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
//   Yannick Casamatta, Thales - Original Author
//
// Description:
// Functional test of the stateful and long-latency instructions of the example coprocessor,
// on a NON speculative path only (every coprocessor instruction is architecturally executed).
// Expected values are architectural (sequential semantics). Exit code = number of the first
// failing check (0 = pass).

#include "cvxif_macros.h"

#define CHECK(n, reg, val) \
    li t6, val;            \
    li t5, n;              \
    bne reg, t6, fail

  .globl main
main:
    # ---- stateful: accumulator
    li a0, 5
    cus_acc_set a0              # ACC = 5
    cus_acc_get a1
    CHECK(1, a1, 5)
    li a0, 7
    cus_acc_add a2, a0          # ACC = 12
    CHECK(2, a2, 12)
    cus_acc_add a2, a0          # ACC = 19
    cus_acc_add a2, a0          # ACC = 26
    CHECK(3, a2, 26)
    cus_acc_get a3
    CHECK(4, a3, 26)

    # ---- long latency, dependent use
    li a0, 1234
    li a1, 5678
    cus_mul_long a2, a0, a1
    addi a3, a2, 1              # RAW on a long result
    CHECK(5, a3, 7006653)       # 1234*5678 + 1

    # ---- several long operations in flight, results out of order
    li a0, 100
    li a1, 40                   # wait 41 cycles
    li a4, 200
    li a5, 0                    # wait 1 cycle
    cus_wait s0, a0, a1         # slow, issued first
    cus_wait s1, a4, a5         # fast, issued second: completes first
    li a6, 3
    li a7, 9
    cus_mul_long s2, a6, a7     # 16 cycles
    add s3, s0, s1
    add s3, s3, s2
    CHECK(6, s3, 327)           # 100 + 200 + 27

    # ---- stateful + long: multiply-accumulate
    li a0, 10
    cus_acc_set a0              # ACC = 10
    li a0, 3
    li a1, 4
    cus_macc_long a2, a0, a1    # ACC = 10 + 12 = 22
    cus_macc_long a3, a0, a1    # ACC = 34 (depends on the previous MACC through ACC)
    cus_acc_add a4, a0          # ACC = 37 (stateful after a long stateful)
    CHECK(7, a2, 22)
    CHECK(8, a3, 34)
    CHECK(9, a4, 37)
    cus_acc_get a5
    CHECK(10, a5, 37)

    # ---- mix: long stateful in flight while short non-stateful ones complete
    li a0, 0
    cus_acc_set a0              # ACC = 0
    li a0, 6
    li a1, 7
    cus_macc_long s4, a0, a1    # ACC = 42
    cus_add s5, a0, a1          # 13, completes before the MACC
    li a2, 2
    li a3, 30
    cus_wait s6, a2, a3         # 2 after 31 cycles
    cus_acc_get s7              # 42: must see the MACC, in program order
    CHECK(11, s5, 13)
    CHECK(12, s6, 2)
    CHECK(13, s4, 42)
    CHECK(14, s7, 42)

pass:
    li a0, 0
    jal exit
fail:
    mv a0, t5
    jal exit
