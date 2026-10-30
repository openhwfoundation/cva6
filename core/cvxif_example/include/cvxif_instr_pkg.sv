// Copyright 2021 Thales DIS design services SAS
// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Guillaume Chauvon, Thales - Original Author
//   Yannick Casamatta, Thales - Stateful and long-latency instructions



package cvxif_instr_pkg;

  typedef enum logic [4:0] {
    ILLEGAL = 5'b00000,
    NOP = 5'b00001,
    ADD = 5'b00010,
    DOUBLE_RS1 = 5'b00011,
    DOUBLE_RS2 = 5'b00100,
    ADD_MULTI = 5'b00101,
    MADD_RS3_R4 = 5'b00110,
    MSUB_RS3_R4 = 5'b00111,
    NMADD_RS3_R4 = 5'b01000,
    NMSUB_RS3_R4 = 5'b01001,
    ADD_RS3_R = 5'b01111,
    // Stateful instructions: read and/or write the coprocessor accumulator (architectural state)
    ACC_SET = 5'b10000,  // acc <= rs1                     (no writeback)
    ACC_ADD = 5'b10001,  // acc <= acc + rs1 ; rd <= acc + rs1
    ACC_GET = 5'b10010,  // rd <= acc
    // Long-latency instructions (pipelined long unit, several in flight)
    MUL_LONG = 5'b10011,  // rd <= rs1 * rs2 (low XLEN bits), LongLatency cycles
    WAIT_LONG = 5'b10100,  // rd <= rs1 after rs2[5:0] + 1 cycles (variable latency)
    // Stateful and long-latency
    MACC_LONG = 5'b10101  // acc <= acc + rs1 * rs2 ; rd <= acc + rs1 * rs2, LongLatency cycles
  } opcode_t;

  // Depth of the age-ordered table of accepted offloaded instructions in the example coprocessor
  parameter int unsigned CoproQueueDepth = 4;

  // Two classes of coprocessor instructions (the coprocessor chooses, per instruction):
  // - stateless (ALU, single or multi-cycle): executed speculatively as soon as issued; the result
  //   is only returned after the commit transaction (commit_kill = 0), dropped if killed;
  // - stateful (read/modify the coprocessor accumulator): executed only once non-speculative, i.e.
  //   after commit_kill = 0, in program order (like a store at the head of a load/store unit).
  function automatic logic is_stateful_op(opcode_t op);
    return op inside {ACC_SET, ACC_ADD, ACC_GET, MACC_LONG};
  endfunction


  typedef struct packed {
    logic accept;
    logic writeback;  // TODO depends on dualwrite
    logic [2:0] register_read;  // TODO Nr read ports
  } issue_resp_t;

  typedef struct packed {
    logic        accept;
    logic [31:0] instr;
  } compressed_resp_t;

  typedef struct packed {
    logic [31:0] instr;
    logic [31:0] mask;
    issue_resp_t resp;
    opcode_t     opcode;
  } copro_issue_resp_t;


  typedef struct packed {
    logic [15:0]      instr;
    logic [15:0]      mask;
    compressed_resp_t resp;
  } copro_compressed_resp_t;

  // RISC-V instructions of the example coprocessor
  parameter int unsigned NbInstr = 16;
  parameter copro_issue_resp_t CoproInstr[NbInstr] = '{
      '{
          // Custom Nop
          instr:
          32'b00000_00_00000_00000_0_00_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b0, register_read : {1'b0, 1'b0, 1'b0}},
          opcode : NOP
      },
      '{
          // Custom Add : cus_add rd, rs1, rs2
          instr:
          32'b00000_00_00000_00000_0_01_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b1}},
          opcode : ADD
      },
      '{
          // Custom Add rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_01_00000_00000_0_01_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b0, 1'b1}},
          opcode : DOUBLE_RS1
      },
      '{
          // Custom Add rs2 : cus_add rd, rs2, rs2
          instr:
          32'b00000_10_00000_00000_0_01_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b0}},
          opcode : DOUBLE_RS2
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_11_00000_00000_0_01_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b1}},
          opcode : ADD_MULTI
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00001_00_00000_00000_0_01_00000_1111011,  // custom3 opcode
          mask: 32'b11111_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b1, 1'b1, 1'b1}},
          opcode : ADD_RS3_R
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_00_00000_00000_0_00_00000_1000011,  // MADD opcode
          mask: 32'b00000_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b1, 1'b1, 1'b1}},
          opcode : MADD_RS3_R4
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_00_00000_00000_0_00_00000_1000111,  // MSUB opcode
          mask: 32'b00000_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b1, 1'b1, 1'b1}},
          opcode : MSUB_RS3_R4
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_00_00000_00000_0_00_00000_1001011,  // NMSUB opcode
          mask: 32'b00000_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b1, 1'b1, 1'b1}},
          opcode : NMSUB_RS3_R4
      },
      '{
          // Custom Add Multi rs1 : cus_add rd, rs1, rs1
          instr:
          32'b00000_00_00000_00000_0_00_00000_1001111,  // NMADD opcode
          mask: 32'b00000_11_00000_00000_1_11_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b1, 1'b1, 1'b1}},
          opcode : NMADD_RS3_R4
      },
      // Stateful / long-latency instructions: custom3 opcode, funct3 = 2, selected by funct7
      '{
          // cus_acc_set rs1 : acc <= rs1
          instr:
          32'b0000000_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b0, register_read : {1'b0, 1'b0, 1'b1}},
          opcode : ACC_SET
      },
      '{
          // cus_acc_add rd, rs1 : acc <= acc + rs1, rd <= acc + rs1
          instr:
          32'b0000001_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b0, 1'b1}},
          opcode : ACC_ADD
      },
      '{
          // cus_acc_get rd : rd <= acc
          instr:
          32'b0000010_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b0, 1'b0}},
          opcode : ACC_GET
      },
      '{
          // cus_mul_long rd, rs1, rs2 : rd <= rs1 * rs2, LongLatency cycles
          instr:
          32'b0000011_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b1}},
          opcode : MUL_LONG
      },
      '{
          // cus_macc_long rd, rs1, rs2 : acc <= acc + rs1 * rs2, rd <= new acc, LongLatency cycles
          instr:
          32'b0000100_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b1}},
          opcode : MACC_LONG
      },
      '{
          // cus_wait rd, rs1, rs2 : rd <= rs1 after rs2[5:0] + 1 cycles
          instr:
          32'b0000101_00000_00000_010_00000_1111011,
          mask: 32'b1111111_00000_00000_111_00000_1111111,
          resp : '{accept : 1'b1, writeback : 1'b1, register_read : {1'b0, 1'b1, 1'b1}},
          opcode : WAIT_LONG
      }
  };

  parameter int unsigned NbCompInstr = 2;
  parameter copro_compressed_resp_t CoproCompInstr[NbCompInstr] = '{
      // C_NOP
      '{
          instr : 16'b111_0_00000_00000_00,
          mask : 16'b111_1_00000_00000_11,
          resp : '{accept : 1'b1, instr : 32'b00000_00_00000_00000_0_00_00000_1111011}
      },
      '{
          instr : 16'b111_1_00000_00000_00,
          mask : 16'b111_1_00000_00000_11,
          resp : '{accept : 1'b1, instr : 32'b00000_00_00000_00000_0_01_00000_1111011}
      }
  };

endpackage
