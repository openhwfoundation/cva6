/*
 * Copyright 2019 Google LLC
 * Copyright 2023 Thales DIS France SAS
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// ---------------------------------------------------------------------------------------------
// This class is used to generate illegal or HINT instructions.
// The illegal instruction will be generated in binary format and mixed with other valid instr.
// The mixed instruction stream will be stored in data section and loaded to instruction pages
// at run time.
// ---------------------------------------------------------------------------------------------

class cva6_illegal_instr_c extends riscv_illegal_instr;

  `uvm_object_utils(cva6_illegal_instr_c)
  `uvm_object_new

  //Overriding the riscv_illegal_instr to override this constraint, and disable kReservedC* constraint
  constraint reserved_compressed_instr_c {
    solve exception  before reserved_c;
    solve exception  before opcode;
    solve reserved_c before instr_bin;
    solve reserved_c before c_msb;
    solve reserved_c before c_op;
    if (XLEN == 32) {
      //c.addiw is RV64/RV128 only instruction, the encoding is used for C.JAL for RV32C
      reserved_c != kReservedAddiw;
    }
    if (exception == kReservedCompressedInstr) {
      (reserved_c == kIllegalCompressed) -> (instr_bin[15:0] == 0);
      (reserved_c == kReservedAddispn)   -> ((instr_bin[15:5] == '0) && (c_op == 2'b00));
      (reserved_c == kReservedAddiw)     -> ((c_msb == 3'b001) && (c_op == 2'b01) &&
                                             (instr_bin[11:7] == 5'b0));
      reserved_c != kReservedC0;
      reserved_c != kReservedC1;
      reserved_c != kReservedC2;
      (reserved_c == kReservedAddi16sp)  -> ((c_msb == 3'b011) && (c_op == 2'b01) &&
                                             (instr_bin[11:7] == 2) &&
                                             !instr_bin[12] && (instr_bin[6:2] == 0));
      (reserved_c == kReservedLui)       -> ((c_msb == 3'b011) && (c_op == 2'b01) &&
                                             !instr_bin[12] && (instr_bin[6:2] == 0));
      (reserved_c == kReservedJr)        -> (instr_bin == 16'b1000_0000_0000_0010);
      (reserved_c == kReservedLqsp)      -> ((c_msb == 3'b001) && (c_op == 2'b10) &&
                                             (instr_bin[11:7] == 5'b0));
      (reserved_c == kReservedLwsp)      -> ((c_msb == 3'b010) && (c_op == 2'b10) &&
                                             (instr_bin[11:7] == 5'b0));
      (reserved_c == kReservedLdsp)      -> ((c_msb == 3'b011) && (c_op == 2'b10) &&
                                             (instr_bin[11:7] == 5'b0));
    }
  }

  // With +enable_x_extension, part of the illegal instructions are custom-3
  // encodings the CV-X-IF example coprocessor rejects
  bit      x_extension;
  rand bit cvxif_reject;

  // Never generate an encoding the CV-X-IF example coprocessor accepts
  // (core/cvxif_example/include/cvxif_instr_pkg.sv): with a coprocessor it
  // is not illegal, Spike (cvxif extension) executes it.
  constraint cvxif_legal_c {
    solve exception before instr_bin;
    solve opcode before instr_bin;
    solve compressed before instr_bin;
    if (compressed) {
      // CUS_CNOP / CUS_CADD (quadrant 0, funct3 = 3'b111)
      !((instr_bin[1:0] == 2'b00) && (instr_bin[15:13] == 3'b111));
    } else {
      // CUS_NOP, CUS_ADD..CUS_ADD_RS3_RTYPE, CUS_ACC_SET..CUS_WAIT
      (instr_bin[6:0] == 7'b1111011) -> !(
        ((instr_bin[14:12] == 3'd0) && (instr_bin[31:25] == 7'd0)) ||
        ((instr_bin[14:12] == 3'd1) && (instr_bin[31:25] <= 7'd4)) ||
        ((instr_bin[14:12] == 3'd2) && (instr_bin[31:25] <= 7'd5)));
      // CUS_ADD_RS3_{MADD,MSUB,NMSUB,NMADD}
      (instr_bin[6:0] inside {7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111}) ->
        !((instr_bin[14:12] == 3'd0) && (instr_bin[26:25] == 2'b00));
    }
  }

  constraint cvxif_reject_c {
    if (!x_extension) {
      cvxif_reject == 1'b0;
    } else {
      cvxif_reject dist {1'b1 := 1, 1'b0 := 1};
    }
    if (cvxif_reject) {
      exception == kIllegalOpcode;
      compressed == 1'b0;
      opcode == 7'b1111011;
    }
  }

  // init() of riscv_illegal_instr is not virtual: read the option here
  function void pre_randomize();
    cva6_instr_gen_config_c cfg_cva6;
    x_extension = (cfg != null) && $cast(cfg_cva6, cfg) && cfg_cva6.enable_x_extension;
  endfunction

  function void post_randomize();
    super.post_randomize();
    if (cvxif_reject) comment = {comment, " cvxif_rejected"};
  endfunction

  // Invalid SYSTEM instructions
  constraint system_instr_c {
    if (!(SUPERVISOR_MODE inside {supported_privileged_mode})) {
       if (exception == kIllegalSystemInstr) {
         opcode == 7'b1110011;
         func3 == 3'b000;
         // Constrain the upper 12 bits to generate SRET instruction
         instr_bin[31:20] == 12'b100000010;
       }
    }
  }

endclass
