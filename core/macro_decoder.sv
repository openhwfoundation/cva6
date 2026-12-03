// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Author: Rohan Arshid, 10xEngineers
// Date: 22.01.2024
// Description: Contains the logic for decoding cm.push, cm.pop, cm.popret,
//              cm.popretz, cm.mvsa01, and cm.mva01s instructions of the
//              Zcmp Extension

module macro_decoder #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty
) (
    input  logic [31:0] instr_i,
    input  logic        clk_i,                      // Clock
    input  logic        rst_ni,                     // Synchronous reset
    input  logic        flush_i,                    // Drop a macro instruction being expanded
    input  logic        is_macro_instr_i,           // Instruction is of macro extension
    input  logic        illegal_instr_i,            // From compressed decoder
    input  logic        is_compressed_i,
    input  logic        issue_ack_i,                // Check if the instruction is acknowledged
    output logic [31:0] instr_o,
    output logic        illegal_instr_o,
    output logic        is_compressed_o,
    output logic        fetch_stall_o,              // Wait while push/pop/move instructions expand
    output logic        is_last_macro_instr_o,
    output logic        is_double_rd_macro_instr_o
);

  // FSM States
  typedef enum logic [2:0] {
    IDLE,
    INIT,
    PUSHADDI,
    POPNRET,
    MOVE
  } state_t;

  state_t state_d, state_q;

  // Instruction Types
  typedef enum logic [2:0] {
    PUSH,
    POP,
    POPRETZ,
    POPRET,
    MVA01S,
    MVSA01
  } instr_t;

  instr_t macro_instr;

  // Temporary registers
  logic [3:0] reg_numbers, reg_numbers_q, reg_numbers_d;
  logic [11:0] stack_adj;
  logic [4:0] xreg1, xreg2, store_reg, store_reg_q, store_reg_d;
  logic popretz_inst_q, popretz_inst_d;
  logic [11:0] offset_reg, offset_q, offset_d;
  logic [31:0] instr_o_reg;
  localparam logic [11:0] xlen_bytes = 12'(CVA6Cfg.XLEN / 8);
  localparam logic [2:0] funct3 = CVA6Cfg.IS_XLEN32 ? 3'b010 : 3'b011;

  assign instr_o = instr_o_reg;
  always_comb begin
    illegal_instr_o            = 1'b0;
    fetch_stall_o              = 1'b0;
    is_last_macro_instr_o      = 1'b0;
    is_double_rd_macro_instr_o = 1'b0;
    is_compressed_o            = is_macro_instr_i ? 1'b1 : is_compressed_i;
    reg_numbers                = '0;
    stack_adj                  = '0;
    macro_instr                = PUSH;
    xreg1                      = '0;
    xreg2                      = '0;
    store_reg                  = '0;
    instr_o_reg                = instr_i;
    state_d                    = state_q;
    offset_d                   = offset_q;
    reg_numbers_d              = reg_numbers_q;
    store_reg_d                = store_reg_q;
    popretz_inst_d             = popretz_inst_q;

    if (is_macro_instr_i) begin

      unique case (instr_i[12:10])
        // push or pop
        3'b110: begin
          if (instr_i[7:4] < 4'b0100) begin
            illegal_instr_o = 1'b1;
            instr_o_reg     = instr_i;
          end

          unique case (instr_i[9:8])
            2'b00: begin
              macro_instr = PUSH;
            end
            2'b10: begin
              macro_instr = POP;
            end
            default: begin
              illegal_instr_o = 1'b1;
              instr_o_reg     = instr_i;
            end
          endcase
        end
        // popret or popretz
        3'b111: begin
          if (instr_i[7:4] < 4'b0100) begin
            illegal_instr_o = 1'b1;
            instr_o_reg     = instr_i;
          end

          unique case (instr_i[9:8])
            2'b00: begin
              macro_instr = POPRETZ;
            end
            2'b10: begin
              macro_instr = POPRET;
            end
            default: begin
              illegal_instr_o = 1'b1;
              instr_o_reg     = instr_i;
            end
          endcase
        end
        // mvq01s or mvsa01
        3'b011: begin
          unique case (instr_i[6:5])
            2'b01: begin
              macro_instr = MVSA01;
            end
            2'b11: begin
              macro_instr = MVA01S;
            end
            default: begin
              illegal_instr_o = 1'b1;
              instr_o_reg     = instr_i;
            end
          endcase
        end
        default: begin
          illegal_instr_o = 1'b1;
          instr_o_reg     = instr_i;
        end
      endcase

      // Calculate xreg1 & xreg2 for move instructions
      if (macro_instr == MVSA01 || macro_instr == MVA01S) begin
        if (macro_instr == MVA01S || instr_i[9:7] != instr_i[4:2]) begin
          xreg1 = {instr_i[9:8] > 0, instr_i[9:8] == 0, instr_i[9:7]};
          xreg2 = {instr_i[4:3] > 0, instr_i[4:3] == 0, instr_i[4:2]};
        end else begin
          illegal_instr_o = 1'b1;
          instr_o_reg     = instr_i;
        end
      end else begin
        xreg1 = '0;
        xreg2 = '0;
      end

      // push/pop/popret/popretz instructions
      unique case (instr_i[7:4])
        4'b0100: reg_numbers = 4'd1;
        4'b0101: reg_numbers = 4'd2;
        4'b0110: reg_numbers = 4'd3;
        4'b0111: reg_numbers = 4'd4;
        4'b1000: reg_numbers = 4'd5;
        4'b1001: reg_numbers = 4'd6;
        4'b1010: reg_numbers = 4'd7;
        4'b1011: reg_numbers = 4'd8;
        4'b1100: reg_numbers = 4'd9;
        4'b1101: reg_numbers = 4'd10;
        4'b1110: reg_numbers = 4'd11;
        4'b1111: reg_numbers = 4'd13;
        default: reg_numbers = '0;
      endcase

      stack_adj = (((reg_numbers * xlen_bytes) + 12'd15) & ~12'd15) + {6'b0, instr_i[3:2], 4'b0000};
    end else begin
      illegal_instr_o = illegal_instr_i;
      instr_o_reg     = instr_i;
    end

    unique case (state_q)
      IDLE: begin
        if (is_macro_instr_i && !illegal_instr_o) begin
          reg_numbers_d = reg_numbers - 1'b1;
          state_d = issue_ack_i ? INIT : IDLE;
          case (macro_instr)
            PUSH: begin
              // We push 1 register in IDLE, so we prepare the next
              // offset in case we have to go into INIT
              offset_d = -(2 * xlen_bytes);
            end
            POP, POPRETZ, POPRET: begin
              offset_d = stack_adj - (2 * xlen_bytes);
              offset_reg = stack_adj - xlen_bytes;
              popretz_inst_d = macro_instr == POPRETZ;
            end
            default: ;
          endcase
          // when rlist is 4, max reg is x18 i.e. 14(const) + 4
          // when rlist is 12, max reg is x27 i.e. 15(const) + 12
          store_reg_d = 4'd13 + reg_numbers;
          store_reg   = 4'd14 + reg_numbers;

          if (macro_instr == MVSA01) begin
            fetch_stall_o = 1'b1;
            is_double_rd_macro_instr_o = 1'b1;
            // addi xreg1, a0, 0
            instr_o_reg = {12'h0, 5'hA, 3'h0, xreg1, riscv::OpcodeOpImm};
            state_d = issue_ack_i ? MOVE : IDLE;
          end else if (macro_instr == MVA01S) begin
            fetch_stall_o = 1'b1;
            is_double_rd_macro_instr_o = 1'b1;
            // addi a0, xreg1, 0
            instr_o_reg = {12'h0, xreg1, 3'h0, 5'hA, riscv::OpcodeOpImm};
            state_d = issue_ack_i ? MOVE : IDLE;
          end else begin
            fetch_stall_o = 1'b1;  // stall inst fetch
            if (reg_numbers == 4'd1) begin
              store_reg = 5'h1;
              state_d   = issue_ack_i ? PUSHADDI : IDLE;
            end else if (reg_numbers == 4'd2) begin
              store_reg = 5'h8;
            end else if (reg_numbers == 4'd3) begin
              store_reg = 5'h9;
            end

            unique case (macro_instr)
              PUSH: begin
                static logic [11:0] minus = -xlen_bytes;
                instr_o_reg = {
                  minus[11:5], store_reg, 5'h2, funct3, minus[4:0], riscv::OpcodeStore
                };
              end
              POP, POPRET, POPRETZ: begin
                instr_o_reg = {offset_reg, 5'h2, funct3, store_reg, riscv::OpcodeLoad};
              end
              default: ;
            endcase
          end
        end
      end

      INIT: begin
        fetch_stall_o = is_macro_instr_i;  // stall inst fetch
        if (issue_ack_i) begin
          store_reg = 5'h1;
          if (reg_numbers_q == 4'd1) begin
            state_d = PUSHADDI;
          end else if (reg_numbers_q == 4'd2) begin
            store_reg = 5'h8;
          end else if (reg_numbers_q == 4'd3) begin
            store_reg = 5'h9;
          end else if (reg_numbers_q >= 4'd4 && reg_numbers_q <= 4'd13) begin
            store_reg   = store_reg_q;
            store_reg_d = store_reg_q - 1;
          end

          unique case (macro_instr)
            PUSH: begin
              instr_o_reg = {
                offset_q[11:5], store_reg, 5'h2, funct3, offset_q[4:0], riscv::OpcodeStore
              };
            end
            POP, POPRET, POPRETZ: begin
              instr_o_reg = {offset_q, 5'h2, funct3, store_reg, riscv::OpcodeLoad};
            end
            default: ;
          endcase
          reg_numbers_d = reg_numbers_q - 1;
          offset_d = offset_q - xlen_bytes;  // decrement offset
        end
      end

      MOVE: begin
        case (macro_instr)
          MVSA01: begin
            if (issue_ack_i) begin
              // addi xreg2, a1, 0
              instr_o_reg = {12'h0, 5'hB, 3'h0, xreg2, riscv::OpcodeOpImm};
              fetch_stall_o = 1'b0;
              is_last_macro_instr_o = 1'b1;
              is_double_rd_macro_instr_o = 1'b1;
              state_d = IDLE;
            end
          end
          MVA01S: begin
            if (issue_ack_i) begin
              // addi a1, xreg2, 0
              instr_o_reg = {12'h0, xreg2, 3'h0, 5'hB, riscv::OpcodeOpImm};
              fetch_stall_o = 1'b0;
              is_last_macro_instr_o = 1'b1;
              is_double_rd_macro_instr_o = 1'b1;
              state_d = IDLE;
            end
          end
          default: begin
            illegal_instr_o = 1'b1;
            instr_o_reg     = instr_i;
          end
        endcase
      end

      PUSHADDI: begin
        if (issue_ack_i) begin
          if (macro_instr == PUSH) begin
            instr_o_reg = {-stack_adj, 5'h2, 3'h0, 5'h2, riscv::OpcodeOpImm};
          end else begin
            instr_o_reg = {stack_adj, 5'h2, 3'h0, 5'h2, riscv::OpcodeOpImm};
          end

          if (macro_instr == PUSH || macro_instr == POP) begin
            state_d = IDLE;
            fetch_stall_o = 1'b0;
            is_last_macro_instr_o = 1'b1;
          end else if (macro_instr == POPRETZ || macro_instr == POPRET) begin
            state_d = POPNRET;
            fetch_stall_o = 1'b1;
          end
        end else begin
          fetch_stall_o = 1'b1;
        end
      end

      POPNRET: begin
        unique case (popretz_inst_q)
          1'b1: begin
            if (issue_ack_i) begin
              instr_o_reg = {12'h0, 5'h0, 3'h0, 5'hA, riscv::OpcodeOpImm};  //addi a0, zero, 0x0
              popretz_inst_d = 1'b0;
            end
            fetch_stall_o = 1'b1;
          end
          1'b0: begin
            if (issue_ack_i) begin
              instr_o_reg = {12'h0, 5'h1, 3'h0, 5'h0, riscv::OpcodeJalr};  //ret - jalr x0, x1, 0
              state_d = IDLE;
              fetch_stall_o = 1'b0;
              is_last_macro_instr_o = 1'b1;
            end else begin
              fetch_stall_o = 1'b1;
            end
          end
        endcase
      end
      default: begin
        state_d = IDLE;
      end
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      state_q <= IDLE;
      offset_q <= '0;
      popretz_inst_q <= '0;
      reg_numbers_q <= '0;
      store_reg_q <= '0;
    end else begin
      // A flushed macro instruction leaves its expansion: the next one starts
      // from IDLE, not from the micro-op the flushed one stopped at
      state_q <= flush_i ? IDLE : state_d;
      offset_q <= offset_d;
      reg_numbers_q <= reg_numbers_d;
      store_reg_q <= store_reg_d;
      popretz_inst_q <= popretz_inst_d;
    end
  end
endmodule
