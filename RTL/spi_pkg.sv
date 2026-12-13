//------------------------------------------------------------------------------
// spi_pkg.sv
// Author : Preethi
// ECE-571 Fall 2026 Final Project : APB-Controlled SPI Master
//
// Shared constants for the design and the testbench: register map, bit
// positions inside each register, reset values and helper functions.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

package spi_pkg;

  //--------------------------------------------------------------------------
  // Global parameters
  //--------------------------------------------------------------------------
  localparam int APB_AW     = 8;    // APB address width (byte address)
  localparam int APB_DW     = 32;   // APB data width
  localparam int FIFO_DEPTH = 8;    // TX and RX FIFO depth (power of 2)
  localparam int LVL_W      = $clog2(FIFO_DEPTH) + 1;  // FIFO level width
  localparam int NUM_CS     = 4;    // number of chip-select lines
  localparam int CS_W       = $clog2(NUM_CS);
  localparam int DIV_W      = 16;   // clock divider width

  //--------------------------------------------------------------------------
  // Register map (byte offsets)
  //--------------------------------------------------------------------------
  localparam logic [APB_AW-1:0] ADDR_CTRL     = 8'h00;  // RW
  localparam logic [APB_AW-1:0] ADDR_CLKDIV   = 8'h04;  // RW
  localparam logic [APB_AW-1:0] ADDR_STATUS   = 8'h08;  // RO
  localparam logic [APB_AW-1:0] ADDR_TXDATA   = 8'h0C;  // WO  (push TX FIFO)
  localparam logic [APB_AW-1:0] ADDR_RXDATA   = 8'h10;  // RO  (pop RX FIFO)
  localparam logic [APB_AW-1:0] ADDR_INT_EN   = 8'h14;  // RW
  localparam logic [APB_AW-1:0] ADDR_INT_STAT = 8'h18;  // RW1C
  localparam logic [APB_AW-1:0] ADDR_LAST     = ADDR_INT_STAT;

  //--------------------------------------------------------------------------
  // CTRL register fields
  //--------------------------------------------------------------------------
  localparam int CTRL_EN       = 0;   // 1 = engine enabled
  localparam int CTRL_CPOL     = 1;   // SCLK idle level
  localparam int CTRL_CPHA     = 2;   // 0 = sample leading edge, 1 = trailing
  localparam int CTRL_LSB      = 3;   // 1 = LSB first, 0 = MSB first
  localparam int CTRL_WLEN     = 4;   // [5:4] word length (see wlen encoding)
  localparam int CTRL_CS       = 6;   // [7:6] chip-select index
  localparam int CTRL_LOOP     = 8;   // 1 = internal loopback MOSI -> MISO
  localparam int CTRL_TXFLUSH  = 9;   // write 1 : clear TX FIFO (self clearing)
  localparam int CTRL_RXFLUSH  = 10;  // write 1 : clear RX FIFO (self clearing)
  localparam logic [31:0] CTRL_RW_MASK = 32'h0000_01FF;  // stored bits

  // Word length encoding (CTRL[5:4])
  localparam logic [1:0] WLEN_8    = 2'b00;
  localparam logic [1:0] WLEN_16   = 2'b01;
  localparam logic [1:0] WLEN_32   = 2'b10;
  localparam logic [1:0] WLEN_RSVD = 2'b11;  // reserved: behaves as 8 bits

  //--------------------------------------------------------------------------
  // CLKDIV register : SCLK half period = (DIV + 1) PCLK cycles
  //                   f_sclk = f_pclk / (2 * (DIV + 1))
  //--------------------------------------------------------------------------
  localparam logic [31:0] CLKDIV_MASK  = 32'h0000_FFFF;
  localparam logic [15:0] CLKDIV_RESET = 16'd3;

  //--------------------------------------------------------------------------
  // STATUS register fields (read only)
  //--------------------------------------------------------------------------
  localparam int STAT_BUSY     = 0;
  localparam int STAT_TX_EMPTY = 1;
  localparam int STAT_TX_FULL  = 2;
  localparam int STAT_RX_EMPTY = 3;
  localparam int STAT_RX_FULL  = 4;
  localparam int STAT_TX_LVL   = 8;   // [11:8]
  localparam int STAT_RX_LVL   = 12;  // [15:12]
  localparam logic [31:0] STATUS_RESET = 32'h0000_000A;  // TX & RX empty

  //--------------------------------------------------------------------------
  // INT_EN / INT_STAT fields
  //--------------------------------------------------------------------------
  localparam int INT_DONE   = 0;  // a word finished shifting
  localparam int INT_TXOVF  = 1;  // TXDATA written while TX FIFO full
  localparam int INT_RXOVF  = 2;  // received word dropped, RX FIFO full
  localparam int INT_RXUNF  = 3;  // RXDATA read while RX FIFO empty
  localparam int INT_IDLE   = 4;  // engine returned to idle (CS released)
  localparam int NUM_INT    = 5;
  localparam logic [31:0] INT_MASK = 32'h0000_001F;

  //--------------------------------------------------------------------------
  // Helpers
  //--------------------------------------------------------------------------
  // Number of bits per word for a WLEN code (reserved code -> 8)
  function automatic logic [5:0] wlen_bits(input logic [1:0] wlen);
    case (wlen)
      WLEN_16: return 6'd16;
      WLEN_32: return 6'd32;
      default: return 6'd8;
    endcase
  endfunction

  // Mask with the low n bits set (n = 8, 16 or 32)
  function automatic logic [31:0] width_mask(input logic [5:0] n);
    return (n >= 6'd32) ? 32'hFFFF_FFFF : ((32'h1 << n) - 32'h1);
  endfunction

endpackage : spi_pkg
