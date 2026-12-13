//------------------------------------------------------------------------------
// spi_shifter.sv
// Author : Ethan
// TX and RX shift registers.
//  - load   : put a new TX word in the TX shift register, clear RX
//  - shift  : move the next TX bit onto MOSI
//  - sample : capture one MISO bit
//  - nbits  : 8, 16 or 32 (latched word length)
//  - lsb    : 1 = LSB first, 0 = MSB first
// The received word is right aligned in rx_word (unused upper bits are 0).
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_shifter
  import spi_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        load,
  input  logic [31:0] load_data,
  input  logic        shift,
  input  logic        sample,
  input  logic        lsb,
  input  logic [5:0]  nbits,
  input  logic        miso_in,
  output logic        mosi_out,
  output logic [31:0] rx_word
);

  logic [31:0] tx_sr, rx_sr;

  // Current bit on MOSI: bit 0 (LSB first) or bit nbits-1 (MSB first)
  assign mosi_out = lsb ? tx_sr[0] : tx_sr[5'(nbits - 6'd1)];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx_sr <= '0;
      rx_sr <= '0;
    end else if (load) begin
      tx_sr <= load_data;
      rx_sr <= '0;
    end else begin
      if (shift)
        tx_sr <= lsb ? (tx_sr >> 1) : (tx_sr << 1);
      if (sample)
        rx_sr <= lsb ? ((rx_sr >> 1) | (32'(miso_in) << (nbits - 6'd1)))
                     : {rx_sr[30:0], miso_in};
    end
  end

  assign rx_word = rx_sr & width_mask(nbits);

endmodule : spi_shifter
