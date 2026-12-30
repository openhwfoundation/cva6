# ------------------------------------------------------------------------------
#   Copyright 2026 National University of Singapore
#
#   Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
#   you may not use this file except in compliance with the License.
#   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
#   You may obtain a copy of the License at https://solderpad.org/licenses/
#
#   Contributors:
#     Flavien Solt, National University of Singapore - Original Author
# ------------------------------------------------------------------------------
#   sdtrig_match_reserved.S
#
#   mcontrol6.match is WARL and the values 6, 7, 10, 11, 14 and 15 are
#   reserved: written to tdata1, none of them may read back. A supported
#   value (2, greater or equal) is written first and must read back, so the
#   write itself is known to reach the field.
#
#   Requires Sdtrig and SdtrigMcontrol6 with the match value 2 supported.
#   Exit code: 0 on success, 1 if match=2 does not read back, else 16 plus
#   the reserved value that read back.
# ------------------------------------------------------------------------------

#include "sdtrig_xlen.h"

    .text
    .option norvc

    .globl main
main:
    csrw 0x7a0, zero            # tselect = 0

    li   t1, TDATA1_VAL(6, 0, 0, 0x0000140)         # type 6, match 2, m, no operation
    csrw 0x7a1, t1
    csrr t1, 0x7a1
    srli t1, t1, 7
    andi t1, t1, 0xf
    li   t2, 2
    li   a0, 1
    bne  t1, t2, done

    li   s2, 6                  # reserved match values: 6, 7, 10, 11, 14, 15
    li   s3, 0xccc0             # bit v set for each reserved value v
1:  srl  t1, s3, s2
    andi t1, t1, 1
    beqz t1, 2f
    slli t1, s2, 7
    li   t2, TDATA1_VAL(6, 0, 0, 0x0000040)         # type 6, m, no operation
    or   t1, t1, t2
    csrw 0x7a1, t1
    csrr t1, 0x7a1
    srli t1, t1, 7
    andi t1, t1, 0xf
    addi a0, s2, 16
    beq  t1, s2, done           # a reserved value read back
2:  addi s2, s2, 1
    li   t1, 16
    bltu s2, t1, 1b
    li   a0, 0

done:
    li   t1, TDATA1_VAL(6, 0, 0, 0x0000040)
    csrw 0x7a1, t1
    ret
