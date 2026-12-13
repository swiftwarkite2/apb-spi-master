//------------------------------------------------------------------------------
// spi_if.sv
// Author : Preethi
// SPI pins. MISO is driven by the SPI slave model in the testbench.
// pclk is included only so testbench components can count PCLK cycles.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

interface spi_if (input logic pclk);
  import spi_pkg::*;

  logic              sclk;
  logic              mosi;
  logic              miso;
  logic [NUM_CS-1:0] cs_n;
  logic              irq;
  logic              presetn;   // copy of reset, used to abort frames cleanly

  modport SLAVE (input sclk, mosi, cs_n, presetn, pclk, output miso);
  modport MON   (input sclk, mosi, miso, cs_n, irq, presetn, pclk);

endinterface : spi_if
