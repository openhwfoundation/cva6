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
// Description: Instructions of the example coprocessor of CVA6
// (core/cvxif_example/include/cvxif_instr_pkg.sv), for the CV-X-IF agent.


`ifndef __UVME_CVXIF_EXAMPLE_MODEL_SV__
`define __UVME_CVXIF_EXAMPLE_MODEL_SV__


/**
 * Instructions of the example coprocessor of CVA6
 * (core/cvxif_example/include/cvxif_instr_pkg.sv), for the CV-X-IF agent.
 *
 * The encodings, the registers read and the write-back are those of
 * cvxif_instr_pkg::CoproInstr and CoproCompInstr, so the agent and the RTL
 * coprocessor accept the same instructions. The accumulator is the
 * architectural state of the coprocessor, one per hart.
 */
class uvme_cvxif_example_model_c extends uvma_cvxif_copro_model_c;

   `uvm_object_utils(uvme_cvxif_example_model_c)

   // Accumulator of each hart
   uvma_cvxif_data_t  acc[uvma_cvxif_hartid_t];

   // Latency of cus_mul_long and cus_macc_long in the RTL coprocessor
   int unsigned  long_latency = 16;

   function new(string name="uvme_cvxif_example_model");
      super.new(name);
   endfunction : new

   virtual function bit compressed(input uvma_cvxif_hartid_t hartid,
                                   input logic [15:0]        instr,
                                   output logic [31:0]       instr32);
      instr32 = '0;
      foreach (cvxif_instr_pkg::CoproCompInstr[i]) begin
         if ((cvxif_instr_pkg::CoproCompInstr[i].mask & instr)
             == cvxif_instr_pkg::CoproCompInstr[i].instr
             && cvxif_instr_pkg::CoproCompInstr[i].resp.accept) begin
            instr32        = cvxif_instr_pkg::CoproCompInstr[i].resp.instr;
            instr32[11:7]  = instr[11:7];
            instr32[19:15] = instr[11:7];
            instr32[24:20] = instr[6:2];
            return 1;
         end
      end
      return 0;
   endfunction : compressed

   // Entry of cvxif_instr_pkg::CoproInstr matching an instruction, -1 if none
   function int find(logic [31:0] instr);
      foreach (cvxif_instr_pkg::CoproInstr[i]) begin
         if ((cvxif_instr_pkg::CoproInstr[i].mask & instr) == cvxif_instr_pkg::CoproInstr[i].instr
             && cvxif_instr_pkg::CoproInstr[i].resp.accept) return i;
      end
      return -1;
   endfunction : find

   virtual function bit issue(input uvma_cvxif_hartid_t          hartid,
                              input logic [31:0]                 instr,
                              output uvma_cvxif_writeregflags_t  writeback,
                              output uvma_cvxif_readregflags_t   register_read);
      int i = find(instr);
      writeback     = '0;
      register_read = '0;
      if (i < 0) return 0;
      writeback     = uvma_cvxif_writeregflags_t'(cvxif_instr_pkg::CoproInstr[i].resp.writeback);
      register_read = uvma_cvxif_readregflags_t'(cvxif_instr_pkg::CoproInstr[i].resp.register_read);
      return 1;
   endfunction : issue

   virtual function uvma_cvxif_data_t execute(input uvma_cvxif_hartid_t hartid,
                                              input logic [31:0]        instr,
                                              input uvma_cvxif_rs_t     rs);
      uvma_cvxif_data_t a = rs[0];
      uvma_cvxif_data_t b = (X_NUM_RS > 1) ? rs[1] : '0;
      uvma_cvxif_data_t c = (X_NUM_RS > 2) ? rs[X_NUM_RS-1] : '0;
      bit three = (X_NUM_RS == 3);
      int i = find(instr);
      if (i < 0) return '0;
      if (!acc.exists(hartid)) acc[hartid] = '0;
      case (cvxif_instr_pkg::CoproInstr[i].opcode)
         cvxif_instr_pkg::ADD, cvxif_instr_pkg::ADD_MULTI: return b + a;
         cvxif_instr_pkg::DOUBLE_RS1:   return a + a;
         cvxif_instr_pkg::DOUBLE_RS2:   return b + b;
         cvxif_instr_pkg::MADD_RS3_R4:  return three ? a + b + c : a + b;
         cvxif_instr_pkg::MSUB_RS3_R4:  return three ? a - b - c : a - b;
         cvxif_instr_pkg::NMADD_RS3_R4: return three ? ~(a + b + c) : ~(a + b);
         cvxif_instr_pkg::NMSUB_RS3_R4: return three ? ~(a - b - c) : ~(a - b);
         cvxif_instr_pkg::ADD_RS3_R:    return three ? c + b + a : b + a;
         cvxif_instr_pkg::MUL_LONG:     return a * b;
         cvxif_instr_pkg::WAIT_LONG:    return a;
         cvxif_instr_pkg::ACC_SET:      begin acc[hartid] = a; return '0; end
         cvxif_instr_pkg::ACC_ADD:      begin acc[hartid] += a; return acc[hartid]; end
         cvxif_instr_pkg::ACC_GET:      return acc[hartid];
         cvxif_instr_pkg::MACC_LONG:    begin acc[hartid] += a * b; return acc[hartid]; end
         default:                       return '0;  // NOP
      endcase
   endfunction : execute

   virtual function int unsigned latency(input uvma_cvxif_hartid_t hartid,
                                         input logic [31:0]        instr,
                                         input uvma_cvxif_rs_t     rs);
      int i = find(instr);
      if (i < 0) return 0;
      case (cvxif_instr_pkg::CoproInstr[i].opcode)
         cvxif_instr_pkg::MUL_LONG, cvxif_instr_pkg::MACC_LONG: return long_latency;
         cvxif_instr_pkg::WAIT_LONG: return (X_NUM_RS > 1) ? rs[1][5:0] + 1 : 1;
         default: return 0;
      endcase
   endfunction : latency

   virtual function void reset();
      acc.delete();
   endfunction : reset

endclass : uvme_cvxif_example_model_c


`endif // __UVME_CVXIF_EXAMPLE_MODEL_SV__
