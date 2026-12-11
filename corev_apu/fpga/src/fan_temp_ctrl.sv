// Copyright 2026 Thales France
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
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
//   EL FORKANI ANAS, Thales France - Original Author
//
// Description: Temperature-controlled PWM fan control (Genesys 2, Kintex-7).
//
//   Input is the 12-bit XADC die-temperature code, for example the
//   `device_temp` output of the DDR3 MIG (the MIG already instantiates the
//   only XADC of the device). Conversion (UG480):
//       T[degC] = code * 503.975 / 4096 - 273.15
//
//   behavior:
//            - fan is off below 40 C
//            - fan starts at 50 C, at 40% speed, with 0.5 s at full speed first 
//            - speed goes up linearly to 100 % at 65 C
//            - once running the fan only stops when T goes back below 40 C
//            - speed goes up immediatly, but goes down slowly (no speed jumps)
//            - full speed during reset of if the temperature is not valid (for safety)
//  The decision is updated every 100 ms. The fan is driven with a 30 Hz PWM.
//  All values can be changed with the parameters


module fan_ctrl_temp #(
  parameter int unsigned CLK_FREQ_HZ = 50_000_000,
  parameter int unsigned PWM_FREQ_HZ = 30,
  parameter int unsigned T_OFF_C     = 40,   // stop at or below (degC)
  parameter int unsigned T_ON_C      = 50,   // start at or above (degC)
  parameter int unsigned T_FULL_C    = 65,   // 100 % at or above (degC)
  parameter int unsigned DUTY_MIN    = 102,  // duty at T_ON_C, /255 (~40 %)
  parameter int unsigned KICK_MS     = 500,  // 100 % after each start
  parameter int unsigned UPDATE_MS   = 100,  // control loop period
  parameter int unsigned SLEW_DOWN   = 4     // max duty decrease per update
) (
  input  logic              clk_i,
  input  logic              rst_ni,
  input  logic [11:0]       temp_code_i,   // XADC code, any clock domain
  output logic              fan_pwm_o
);

  // XADC code for a temperature in degC (UG480 transfer function)
  function automatic int temp_to_code(input int t_c);
    return ((t_c * 1000 + 273150) * 4096) / 503975;
  endfunction

  localparam int CODE_OFF  = temp_to_code(T_OFF_C);
  localparam int CODE_ON   = temp_to_code(T_ON_C);
  localparam int CODE_FULL = temp_to_code(T_FULL_C);
  localparam int CODE_MIN  = temp_to_code(-40);   // plausibility window
  localparam int CODE_MAX  = temp_to_code(125);

  localparam int SLOPE = ((255 - DUTY_MIN) * 256) / (CODE_FULL - CODE_ON);

  localparam int MS_DIV   = CLK_FREQ_HZ / 1000;
  localparam int STEP_DIV = CLK_FREQ_HZ / (PWM_FREQ_HZ * 256);

  (* ASYNC_REG = "TRUE" *) logic [11:0] temp_s1, temp_s2;
  logic [11:0] temp_s3, temp_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      temp_s1 <= '0;
      temp_s2 <= '0;
      temp_s3 <= '0;
      temp_q  <= '0;
    end else begin
      temp_s1 <= temp_code_i;
      temp_s2 <= temp_s1;
      temp_s3 <= temp_s2;
      if (temp_s2 == temp_s3) temp_q <= temp_s3;  // ignore bits in transition
    end
  end

  logic plausible;
  assign plausible = (int'(temp_q) >= CODE_MIN) && (int'(temp_q) <= CODE_MAX);

  // Time base: 1 ms tick, update tick
  logic [$clog2(MS_DIV)-1:0]       ms_cnt;
  logic [$clog2(UPDATE_MS+1)-1:0]  upd_cnt;
  logic                            ms_tick, upd_tick;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ms_cnt   <= '0;
      upd_cnt  <= '0;
      ms_tick  <= 1'b0;
      upd_tick <= 1'b0;
    end else begin
      ms_tick  <= 1'b0;
      upd_tick <= 1'b0;
      if (ms_cnt == MS_DIV - 1) begin
        ms_cnt  <= '0;
        ms_tick <= 1'b1;
        if (upd_cnt == UPDATE_MS - 1) begin
          upd_cnt  <= '0;
          upd_tick <= 1'b1;
        end else begin
          upd_cnt <= upd_cnt + 1'b1;
        end
      end else begin
        ms_cnt <= ms_cnt + 1'b1;
      end
    end
  end

  // Target duty from temperature 
  logic [7:0]  target;
  logic [11:0] above_on;
  logic [27:0] ramp;

  assign above_on = temp_q - CODE_ON[11:0];
  assign ramp     = above_on * SLOPE[15:0];

  always_comb begin
    if (!plausible || int'(temp_q) >= CODE_FULL) begin
      target = 8'd255;
    end else if (int'(temp_q) >= CODE_ON) begin
      if (DUTY_MIN + ramp[27:8] > 255) target = 8'd255;
      else                             target = DUTY_MIN[7:0] + ramp[15:8];
    end else begin
      target = DUTY_MIN[7:0];  // between T_OFF and T_ON while running
    end
  end

  // Control loop: on/off hysteresis, kick-start, slew-limited duty

  logic                              fan_on;
  logic [$clog2(KICK_MS+1)-1:0]      kick_cnt;
  logic [7:0]                        duty_cur;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      fan_on   <= 1'b1;          
      kick_cnt <= '0;
      duty_cur <= 8'd255;
    end else begin
      if (ms_tick && kick_cnt != 0) kick_cnt <= kick_cnt - 1'b1;

      if (upd_tick) begin
        if (!plausible) begin
          fan_on   <= 1'b1;
          duty_cur <= 8'd255;
        end else if (!fan_on) begin
          duty_cur <= 8'd0;
          if (int'(temp_q) >= CODE_ON) begin
            fan_on   <= 1'b1;
            kick_cnt <= KICK_MS;
            duty_cur <= 8'd255;    // ramps down to target after the kick
          end
        end else if (int'(temp_q) <= CODE_OFF) begin
          fan_on   <= 1'b0;
          duty_cur <= 8'd0;
        end else if (target >= duty_cur) begin
          duty_cur <= target;
        end else if (kick_cnt == 0) begin
          duty_cur <= (duty_cur - target > SLEW_DOWN) ? duty_cur - SLEW_DOWN[7:0]
                                                      : target;
        end
      end
    end
  end

  logic [7:0] duty ;  
  assign duty = (kick_cnt != 0) ? 8'd255 : duty_cur;

  // PWM generator: 256 steps per period
  logic [$clog2(STEP_DIV)-1:0] step_cnt;
  logic [7:0]                  pwm_cnt;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      step_cnt  <= '0;
      pwm_cnt   <= '0;
      fan_pwm_o <= 1'b1;         // full speed while in reset
    end else begin
      if (step_cnt == STEP_DIV - 1) begin
        step_cnt <= '0;
        pwm_cnt  <= pwm_cnt + 1'b1;
      end else begin
        step_cnt <= step_cnt + 1'b1;
      end
      fan_pwm_o <= (duty == 8'd255) || (pwm_cnt < duty);
    end
  end


endmodule