//------------------------------------------------------------------------------
// spi_clk_gen.sv
// Author : Sreya
// Clock generator: produces a one-cycle "tick" every (div + 1) PCLK cycles
// while run = 1, and holds the registered SCLK output.
//
//  - The counter restarts whenever run is low, so every state that uses it
//    gets a full half period.
//  - SCLK follows idle_level while force_idle = 1 (engine idle), otherwise
//    it toggles whenever the control FSM requests it (toggle = 1).
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_clk_gen
  import spi_pkg::*;
(
  input  logic             clk,
  input  logic             rst_n,
  input  logic             run,         // count half periods
  input  logic [DIV_W-1:0] div,         // half period = div + 1 cycles
  input  logic             toggle,      // flip SCLK this cycle
  input  logic             force_idle,  // engine idle: SCLK = idle_level
  input  logic             idle_level,  // CPOL
  output logic             tick,        // half period elapsed
  output logic             sclk
);

  logic [DIV_W-1:0] cnt_q;

  assign tick = run && (cnt_q == div);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)              cnt_q <= '0;
    else if (!run || tick)   cnt_q <= '0;
    else                     cnt_q <= cnt_q + 1'b1;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)          sclk <= 1'b0;
    else if (force_idle) sclk <= idle_level;
    else if (toggle)     sclk <= ~sclk;
  end

endmodule : spi_clk_gen
