//
// Copyright 2020 OpenHW Group
// Copyright 2021 Thales DIS Design Services SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://solderpad.org/licenses/
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
//
// Contributors:
//   Yannick Casamatta, Thales - Rewritten on the instructions of the example coprocessor
//
// Description: Functional coverage of the instructions of the example coprocessor


`ifndef __UVME_CVXIF_COVG_SV__
`define __UVME_CVXIF_COVG_SV__


/*
 * Functional coverage of the instructions of the example coprocessor
 * (core/cvxif_example/include/cvxif_instr_pkg.sv), sampled on each issue
 * transaction seen by the CV-X-IF monitor. An instruction is identified by the
 * entry of cvxif_instr_pkg::CoproInstr that matches it (ILLEGAL: rejected).
 */
typedef enum {CVXIF_VAL_ZERO, CVXIF_VAL_POS, CVXIF_VAL_NEG} uvme_cvxif_val_e;

// Execution class of an instruction in the example coprocessor
typedef enum {
   CVXIF_CLASS_REJECTED,  // not decoded: illegal instruction in the core
   CVXIF_CLASS_SHORT,     // stateless, single cycle
   CVXIF_CLASS_LONG,      // stateless, multi-cycle (cus_mul_long, cus_wait)
   CVXIF_CLASS_STATEFUL   // uses the accumulator: executed once committed
} uvme_cvxif_class_e;

covergroup cg_cvxif_instr(string name) with function sample(
    cvxif_instr_pkg::opcode_t op, uvme_cvxif_class_e op_class, uvme_cvxif_class_e prev_class);
   option.per_instance = 1;
   option.name         = name;

   cp_op         : coverpoint op;
   cp_class      : coverpoint op_class;
   cp_prev_class : coverpoint prev_class;
   // Back-to-back offloaded instructions of every pair of classes
   cross_class_prev_class : cross cp_class, cp_prev_class;
endgroup : cg_cvxif_instr

covergroup cg_cvxif_operands(string name) with function sample(
    cvxif_instr_pkg::opcode_t op, logic [31:0] instr, logic [2:0] reads, bit we,
    uvme_cvxif_val_e rs1_val, uvme_cvxif_val_e rs2_val);
   option.per_instance = 1;
   option.name         = name;

   cp_op  : coverpoint op {ignore_bins REJECTED = {cvxif_instr_pkg::ILLEGAL};}
   cp_rd  : coverpoint instr[11:7] iff (we) {bins RD[] = {[0:31]};}
   cp_rs1 : coverpoint instr[19:15] iff (reads[0]) {bins RS1[] = {[0:31]};}
   cp_rs2 : coverpoint instr[24:20] iff (reads[1]) {bins RS2[] = {[0:31]};}
   cp_rd_is_rs1 : coverpoint (instr[11:7] == instr[19:15]) iff (we && reads[0]);
   cp_rd_is_rs2 : coverpoint (instr[11:7] == instr[24:20]) iff (we && reads[1]);
   cp_rs1_val : coverpoint rs1_val iff (reads[0]);
   cp_rs2_val : coverpoint rs2_val iff (reads[1]);

   // The crosses only keep the instructions that write rd / read the operands
   cross_op_rd_is_rs1 : cross cp_op, cp_rd_is_rs1 {
      ignore_bins NA = binsof(cp_op) intersect {
         cvxif_instr_pkg::NOP, cvxif_instr_pkg::DOUBLE_RS2, cvxif_instr_pkg::ACC_SET,
         cvxif_instr_pkg::ACC_GET};
   }
   cross_op_rd_is_rs2 : cross cp_op, cp_rd_is_rs2 {
      ignore_bins NA = binsof(cp_op) intersect {
         cvxif_instr_pkg::NOP, cvxif_instr_pkg::DOUBLE_RS1, cvxif_instr_pkg::ACC_SET,
         cvxif_instr_pkg::ACC_ADD, cvxif_instr_pkg::ACC_GET};
   }
   cross_op_rs_val : cross cp_op, cp_rs1_val, cp_rs2_val {
      ignore_bins NA = binsof(cp_op) intersect {
         cvxif_instr_pkg::NOP, cvxif_instr_pkg::DOUBLE_RS1, cvxif_instr_pkg::DOUBLE_RS2,
         cvxif_instr_pkg::ACC_SET, cvxif_instr_pkg::ACC_ADD, cvxif_instr_pkg::ACC_GET};
   }
endgroup : cg_cvxif_operands


class uvme_cvxif_covg_c extends uvm_component;

   uvme_cva6_cfg_c  cfg;

   uvm_tlm_analysis_fifo #(uvma_cvxif_req_item_c)  req_item_fifo;

   cg_cvxif_instr     cvxif_instr_cg;
   cg_cvxif_operands  cvxif_operands_cg;

   uvme_cvxif_class_e  prev_class = CVXIF_CLASS_REJECTED;

   `uvm_component_utils(uvme_cvxif_covg_c)

   function new(string name = "cvxif_covg", uvm_component parent = null);
      super.new(name, parent);
   endfunction : new

   function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      void'(uvm_config_db#(uvme_cva6_cfg_c)::get(this, "", "cfg", cfg));
      if (cfg == null) `uvm_fatal("CFG", "Configuration handle is null")
      req_item_fifo     = new("req_item_fifo", this);
      cvxif_instr_cg    = new("cvxif_instr_cg");
      cvxif_operands_cg = new("cvxif_operands_cg");
   endfunction : build_phase

   function uvme_cvxif_val_e val_class(logic [X_RFR_WIDTH-1:0] v);
      if (v == '0) return CVXIF_VAL_ZERO;
      return v[X_RFR_WIDTH-1] ? CVXIF_VAL_NEG : CVXIF_VAL_POS;
   endfunction : val_class

   function uvme_cvxif_class_e op_class(cvxif_instr_pkg::opcode_t op);
      if (op == cvxif_instr_pkg::ILLEGAL) return CVXIF_CLASS_REJECTED;
      if (cvxif_instr_pkg::is_stateful_op(op)) return CVXIF_CLASS_STATEFUL;
      if (op inside {cvxif_instr_pkg::MUL_LONG, cvxif_instr_pkg::WAIT_LONG}) return CVXIF_CLASS_LONG;
      return CVXIF_CLASS_SHORT;
   endfunction : op_class

   function void sample_req(uvma_cvxif_req_item_c req);
      cvxif_instr_pkg::opcode_t op = cvxif_instr_pkg::ILLEGAL;
      logic [2:0] reads = '0;
      bit we = 0;
      foreach (cvxif_instr_pkg::CoproInstr[i]) begin
         if ((cvxif_instr_pkg::CoproInstr[i].mask & req.issue_req.instr)
             == cvxif_instr_pkg::CoproInstr[i].instr) begin
            op    = cvxif_instr_pkg::CoproInstr[i].opcode;
            reads = cvxif_instr_pkg::CoproInstr[i].resp.register_read;
            we    = cvxif_instr_pkg::CoproInstr[i].resp.writeback;
            break;
         end
      end
      cvxif_instr_cg.sample(op, op_class(op), prev_class);
      cvxif_operands_cg.sample(op, req.issue_req.instr, reads, we,
                               val_class(req.register.rs[0]),
                               val_class(req.register.rs[1]));
      prev_class = op_class(op);
   endfunction : sample_req

   task run_phase(uvm_phase phase);
      uvma_cvxif_req_item_c req;
      super.run_phase(phase);
      forever begin
         req_item_fifo.get(req);
         // The monitor also reports compressed-only transactions
         if (req.issue_valid) sample_req(req);
      end
   endtask : run_phase

endclass : uvme_cvxif_covg_c


`endif // __UVME_CVXIF_COVG_SV__
