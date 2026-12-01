// Copyright 2018 - 2019 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 2.0 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-2.0. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Contributors:
//   Florian Zaruba, ETH Zurich - Original Author
//   Luis Vitorio Cargnini, IEEE
//   Yannick Casamatta, Thales

// Description: Instruction scanner
//
// Combinational pre-decode of the instructions presented by instr_realign,
// one instance for all the realign ports, for frontend_predictor: branch,
// jump, jalr, call, return, and the immediate of the predicted target. RVI
// and RVC (with C only) are both decoded; they cannot both match since RVI
// opcodes have bits [1:0] = 2'b11.
//
// Calls and returns follow the link register hints of jalr (link register:
// x1 or x5). rd link only: call (push). rs1 link only, or both links with
// rd != rs1: return (pop), and also a call when rd is a link (pop, then
// push). rd = rs1 = link: call. c.jr is jalr x0, c.jalr is jalr x1.

module instr_scan #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    // Instruction to be predecoded - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.MAX_INSTR_WIDTH-1:0] instr_i,
    // Instruction size, in fragments minus one - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.INSTR_FRAGSIZE_BITS-1:0] fragsize_m1_i,
    // Instruction valid - REALIGN
    input logic [CVA6Cfg.NrInstrRealignPort-1:0] valid_i,
    // Conditional branch - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] is_branch_o,
    // Unconditional jump to an immediate - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] is_jump_o,
    // Return - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] is_return_o,
    // Jump to a register, not a return - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] is_jalr_o,
    // Call, the link register is x1 or x5 - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0] is_call_o,
    // Offset of the target of a jal or a branch, zero for an xRET - BP
    output logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] imm_o
);

  function automatic logic [CVA6Cfg.VLEN-1:0] j_type_imm(logic [31:0] instr);
    return {{44 + CVA6Cfg.VLEN - 64{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};
  endfunction

  function automatic logic [CVA6Cfg.VLEN-1:0] b_type_imm(logic [31:0] instr);
    return {
      {51 + CVA6Cfg.VLEN - 64{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0
    };
  endfunction

  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvi_branch;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvi_jump;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvi_return;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvi_jalr;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvi_call;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] rvi_imm;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_branch;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_jump;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_jr;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_return;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_jalr;
  logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_call;
  logic [CVA6Cfg.NrInstrRealignPort-1:0][CVA6Cfg.VLEN-1:0] rvc_imm;

  // Predicted by the BHT
  assign is_branch_o = valid_i & (rvi_branch | rvc_branch);
  // Push the RAS
  assign is_call_o   = valid_i & (rvi_call | rvc_call);
  // Predicted by the RAS
  assign is_return_o = valid_i & (rvi_return | rvc_return);
  // Target known from the immediate
  assign is_jump_o   = valid_i & (rvi_jump | rvc_jump);
  // Target predicted by the BTB
  assign is_jalr_o   = valid_i & ~is_return_o & (rvi_jalr | rvc_jalr | rvc_jr);

  // The size, not the opcode bits [1:0], selects the immediate: without C
  // a word whose bits [1:0] are not 2'b11 is 32 bits long, and a 48 or 64
  // bit instruction has bits [1:0] = 2'b11 without being RVI
  // Size of a 32-bit instruction in fragments minus one; a fragment wider
  // than 32 bits holds a 32-bit instruction alone: size 0
  localparam int unsigned FRAGSIZE_M1_32BIT =
      CVA6Cfg.MIN_INSTR_WIDTH < 32 ? 32 / CVA6Cfg.MIN_INSTR_WIDTH - 1 : 0;
  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_imm
    assign imm_o[i] = (32'(fragsize_m1_i[i]) == FRAGSIZE_M1_32BIT) ? rvi_imm[i] : rvc_imm[i];
  end

  // -------------------------------------------------------
  // RVI: 32-bit instructions
  // -------------------------------------------------------
  logic [CVA6Cfg.NrInstrRealignPort-1:0] is_xret;

  for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_instr_scan_rvi
    // mret and sret are predicted as a jump to themselves (immediate 0): the
    // fetch spins on their own address and does not run ahead on a path
    // that is never executed, where a fetch miss would delay
    // the redirection to xepc when the xret commits.
    assign is_xret[i] = logic'(instr_i[i][31:30] == 2'b00) & logic'(instr_i[i][28:0] == 29'b10000001000000000000001110011);

    // Return: jalr with rs1 = x1 or x5 and rd != rs1
    assign rvi_return[i] = rvi_jalr[i] & ((instr_i[i][19:15] == 5'd1) | instr_i[i][19:15] == 5'd5)
                                       & (instr_i[i][19:15] != instr_i[i][11:7]);
    // Call: jal or jalr with rd = x1 or x5
    assign rvi_call[i] = (rvi_jalr[i] | rvi_jump[i]) & ((instr_i[i][11:7] == 5'd1) | instr_i[i][11:7] == 5'd5);
    // Bit 3 of the opcode tells JAL from BRANCH; the target of a jalr comes
    // from the BTB
    assign rvi_imm[i] = is_xret[i] ? '0 : (instr_i[i][3]) ? j_type_imm(
        instr_i[i][31:0]
    ) : b_type_imm(
        instr_i[i][31:0]
    );
    assign rvi_branch[i] = (instr_i[i][6:0] == riscv::OpcodeBranch);
    assign rvi_jalr[i] = (instr_i[i][6:0] == riscv::OpcodeJalr);
    assign rvi_jump[i] = logic'(instr_i[i][6:0] == riscv::OpcodeJal) | is_xret[i];
  end

  // -------------------------------------------------------
  // RVC: 16-bit compressed instructions
  // -------------------------------------------------------
  // Without C, a word whose bits [1:0] are not 2'b11 is an illegal 32-bit
  // instruction, never a compressed jump or branch
  if (CVA6Cfg.RVC) begin : gen_rvc
    logic [CVA6Cfg.NrInstrRealignPort-1:0] rv32_rvc_jal;
    logic [CVA6Cfg.NrInstrRealignPort-1:0] rvc_jr_or_jalr;

    for (genvar i = 0; i < CVA6Cfg.NrInstrRealignPort; i++) begin : gen_instr_scan_rvc
      assign rv32_rvc_jal[i] = (CVA6Cfg.IS_XLEN32) & ((instr_i[i][15:13] == riscv::OpcodeC1Jal) & (instr_i[i][1:0] == riscv::OpcodeC1));

      // c.j, and c.jal on RV32
      assign rvc_jump[i] = ((instr_i[i][15:13] == riscv::OpcodeC1J) & (instr_i[i][1:0] == riscv::OpcodeC1)) | rv32_rvc_jal[i];

      // c.jr and c.jalr, rs1 == x0 is reserved
      assign rvc_jr_or_jalr[i] = (instr_i[i][15:13] == riscv::OpcodeC2JalrMvAdd)
                         & (instr_i[i][11:7] != 5'b00000)
                         & (instr_i[i][6:2] == 5'b00000)
                         & (instr_i[i][1:0] == riscv::OpcodeC2);
      // c.jr: no link
      assign rvc_jr[i] = rvc_jr_or_jalr[i] & ~instr_i[i][12];
      // c.jalr: links to x1
      assign rvc_jalr[i] = rvc_jr_or_jalr[i] & instr_i[i][12];
      assign rvc_call[i] = rvc_jalr[i] | rv32_rvc_jal[i];

      assign rvc_branch[i] = ((instr_i[i][15:13] == riscv::OpcodeC1Beqz) | (instr_i[i][15:13] == riscv::OpcodeC1Bnez))
                           & (instr_i[i][1:0] == riscv::OpcodeC1);
      // Return: c.jr with rs1 = x1 or x5, or c.jalr with rs1 = x5 (rd = x1 !=
      // rs1: pop, then push). c.jalr with rs1 = x1 only pushes.
      assign rvc_return[i] = ((instr_i[i][11:7] == 5'd1) | (instr_i[i][11:7] == 5'd5)) & rvc_jr[i]
                           | (instr_i[i][11:7] == 5'd5) & rvc_jalr[i];

      // Bit 14 tells c.beqz/c.bnez from c.j/c.jal; the target of a c.jr or
      // c.jalr comes from the BTB
      assign rvc_imm[i] = (instr_i[i][14]) ? {{56+CVA6Cfg.VLEN-64{instr_i[i][12]}}, instr_i[i][6:5], instr_i[i][2], instr_i[i][11:10], instr_i[i][4:3], 1'b0}
                                           : {{53+CVA6Cfg.VLEN-64{instr_i[i][12]}}, instr_i[i][8], instr_i[i][10:9], instr_i[i][6], instr_i[i][7], instr_i[i][2], instr_i[i][11], instr_i[i][5:3], 1'b0};
    end
  end else begin : gen_no_rvc
    assign rvc_branch = '0;
    assign rvc_jump   = '0;
    assign rvc_jr     = '0;
    assign rvc_return = '0;
    assign rvc_jalr   = '0;
    assign rvc_call   = '0;
    assign rvc_imm    = '0;
  end

endmodule
