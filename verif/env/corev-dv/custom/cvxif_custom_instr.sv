// Copyright 2022 Thales DIS design services SAS
// Copyright 2022 OpenHW Group
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Zineb EL KACIMI - Original Author
//   Yannick Casamatta, Thales - Instructions of the current example coprocessor
// ------------------------------------------------------------------------------ //

`ifndef __CVXIF_CUSTOM_INSTR_SV__
`define __CVXIF_CUSTOM_INSTR_SV__

/**
 * Instructions of the CV-X-IF example coprocessor, generated with
 * +enable_x_extension=1.
 *
 * Encodings: CoproInstr and CoproCompInstr of
 * core/cvxif_example/include/cvxif_instr_pkg.sv (the UVM coprocessor model
 * and the Spike cvxif extension decode the same table):
 * - custom-3 (0x7b), funct3 = 0: CUS_NOP (funct7 = 0);
 * - custom-3, funct3 = 1: CUS_ADD, CUS_DOUBLE_RS1, CUS_DOUBLE_RS2,
 *   CUS_ADD_MULTI, CUS_ADD_RS3_RTYPE (funct7 = 0..4; the rd field is also the
 *   third source, read only with 3 register read ports);
 * - custom-3, funct3 = 2: CUS_ACC_SET, CUS_ACC_ADD, CUS_ACC_GET,
 *   CUS_MUL_LONG, CUS_MACC_LONG, CUS_WAIT (funct7 = 0..5);
 * - MADD/MSUB/NMSUB/NMADD opcodes, funct3 = 0, funct2 = 0: CUS_ADD_RS3_*
 *   (R4, rs3 read only with 3 register read ports); the core offloads them
 *   only when it has no F extension;
 * - compressed quadrant 0, funct4 = 0xe/0xf: CUS_CNOP, CUS_CADD (expanded to
 *   CUS_NOP / CUS_ADD rd, rd, rs2); the core offloads them only on RV32
 *   without F (c.fsw with F, c.sd on RV64).
 * The assembler mnemonics are the macros of user_extension/x_extn_user_define.h.
 */
class cvxif_custom_instr extends riscv_custom_instr;

   rand riscv_reg_t rs3;

   `uvm_object_utils(cvxif_custom_instr)
   `uvm_object_new

   // CUS_CADD rd, rs2: rd is also the first source (field instr[11:7])
   constraint cus_cadd_c {
      if (instr_name == CUS_CADD) {
         rs1 == rd;
      }
   }

   virtual function string get_instr_name();
      get_instr_name = instr_name.name();
      return get_instr_name;
   endfunction : get_instr_name

   // Convert the instruction to assembly code
   virtual function string convert2asm(string prefix = "");
      string asm_str;
      asm_str = format_string(get_instr_name(), MAX_INSTR_STR_LEN);
      case (instr_name)
         CUS_NOP, CUS_CNOP:
            asm_str = get_instr_name();
         CUS_ADD, CUS_DOUBLE_RS1, CUS_DOUBLE_RS2, CUS_ADD_MULTI, CUS_ADD_RS3_RTYPE,
         CUS_MUL_LONG, CUS_MACC_LONG, CUS_WAIT:
            asm_str = $sformatf("%0s %0s, %0s, %0s", asm_str, rd.name(), rs1.name(), rs2.name());
         CUS_ADD_RS3_MADD, CUS_ADD_RS3_MSUB, CUS_ADD_RS3_NMADD, CUS_ADD_RS3_NMSUB:
            asm_str = $sformatf("%0s %0s, %0s, %0s, %0s", asm_str, rd.name(), rs1.name(),
                                rs2.name(), rs3.name());
         CUS_ACC_SET:
            asm_str = $sformatf("%0s %0s", asm_str, rs1.name());
         CUS_ACC_ADD:
            asm_str = $sformatf("%0s %0s, %0s", asm_str, rd.name(), rs1.name());
         CUS_ACC_GET:
            asm_str = $sformatf("%0s %0s", asm_str, rd.name());
         CUS_CADD:
            asm_str = $sformatf("%0s %0s, %0s", asm_str, rd.name(), rs2.name());
      endcase
      comment = {get_instr_name(), " ", comment};
      if (comment != "") begin
         asm_str = {asm_str, " #", comment};
      end
      return asm_str.tolower();
   endfunction : convert2asm

   function bit [6:0] get_opcode();
      case (instr_name) inside
         CUS_NOP, CUS_ADD, CUS_DOUBLE_RS1, CUS_DOUBLE_RS2, CUS_ADD_MULTI, CUS_ADD_RS3_RTYPE,
         CUS_ACC_SET, CUS_ACC_ADD, CUS_ACC_GET, CUS_MUL_LONG, CUS_MACC_LONG,
         CUS_WAIT          : get_opcode = 7'b1111011;
         CUS_ADD_RS3_MADD  : get_opcode = 7'b1000011;
         CUS_ADD_RS3_MSUB  : get_opcode = 7'b1000111;
         CUS_ADD_RS3_NMSUB : get_opcode = 7'b1001011;
         CUS_ADD_RS3_NMADD : get_opcode = 7'b1001111;
         CUS_CNOP, CUS_CADD: get_opcode = 7'b0000000;  // quadrant 0, funct3 = 3'b111
         default : `uvm_fatal(`gfn, $sformatf("Unsupported instruction %0s", instr_name.name()))
      endcase
   endfunction

   virtual function bit [2:0] get_func3();
      case (instr_name) inside
         CUS_NOP, CUS_ADD_RS3_MADD, CUS_ADD_RS3_MSUB, CUS_ADD_RS3_NMADD,
         CUS_ADD_RS3_NMSUB                                                   : get_func3 = 3'b000;
         CUS_ADD, CUS_DOUBLE_RS1, CUS_DOUBLE_RS2, CUS_ADD_MULTI,
         CUS_ADD_RS3_RTYPE                                                   : get_func3 = 3'b001;
         CUS_ACC_SET, CUS_ACC_ADD, CUS_ACC_GET, CUS_MUL_LONG, CUS_MACC_LONG,
         CUS_WAIT                                                            : get_func3 = 3'b010;
      endcase
   endfunction

   virtual function bit [6:0] get_func7();
      case (instr_name)
         CUS_NOP, CUS_ADD, CUS_ACC_SET  : get_func7 = 7'd0;
         CUS_DOUBLE_RS1, CUS_ACC_ADD    : get_func7 = 7'd1;
         CUS_DOUBLE_RS2, CUS_ACC_GET    : get_func7 = 7'd2;
         CUS_ADD_MULTI, CUS_MUL_LONG    : get_func7 = 7'd3;
         CUS_ADD_RS3_RTYPE, CUS_MACC_LONG: get_func7 = 7'd4;
         CUS_WAIT                       : get_func7 = 7'd5;
      endcase
   endfunction

   virtual function bit [1:0] get_func2();
      get_func2 = 2'b00;
   endfunction

   virtual function void set_rand_mode();
      has_imm = 1'b0;
      case (instr_name) inside
         CUS_NOP, CUS_CNOP: begin
            has_rd  = 1'b0;
            has_rs1 = 1'b0;
            has_rs2 = 1'b0;
         end
         CUS_ACC_SET: begin
            has_rd  = 1'b0;
            has_rs2 = 1'b0;
         end
         CUS_ACC_ADD: has_rs2 = 1'b0;
         CUS_ACC_GET: begin
            has_rs1 = 1'b0;
            has_rs2 = 1'b0;
         end
      endcase
      if (instr_name inside {CUS_CNOP, CUS_CADD}) is_compressed = 1'b1;
   endfunction

   function void pre_randomize();
      rd.rand_mode(has_rd);
      rs1.rand_mode(has_rs1);
      rs2.rand_mode(has_rs2);
      imm.rand_mode(has_imm);
      rs3.rand_mode(format == R4_FORMAT);
   endfunction

   virtual function bit is_supported(riscv_instr_gen_config cfg);
      cva6_instr_gen_config_c cfg_cva6;
      bit has_f;
      `DV_CHECK_FATAL($cast(cfg_cva6, cfg), "Could not cast cfg into cfg_cva6")
      if (!cfg_cva6.enable_x_extension) return 0;
      has_f = (RV32F inside {supported_isa}) || (RV64F inside {supported_isa});
      // The core decodes these encodings itself when it has F (fmadd.s & co.)
      if (instr_name inside {CUS_ADD_RS3_MADD, CUS_ADD_RS3_MSUB, CUS_ADD_RS3_NMADD,
                             CUS_ADD_RS3_NMSUB}) begin
         return !has_f;
      end
      // c.fsw with F on RV32, c.sd on RV64
      if (instr_name inside {CUS_CNOP, CUS_CADD}) begin
         return !has_f && (XLEN == 32) && !cfg_cva6.disable_compressed_instr;
      end
      return 1;
   endfunction

endclass

`endif // __CVXIF_CUSTOM_INSTR_SV__
