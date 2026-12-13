//------------------------------------------------------------------------------
// apb_if.sv
// Author : Sreya
// APB interface used by the testbench. PRESETn lives in the interface so a
// test can apply reset in the middle of a simulation.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

interface apb_if (input logic pclk);
  import spi_pkg::*;

  logic                presetn;
  logic                psel;
  logic                penable;
  logic                pwrite;
  logic [APB_AW-1:0]   paddr;
  logic [APB_DW-1:0]   pwdata;
  logic [APB_DW-1:0]   prdata;
  logic                pready;
  logic                pslverr;

  // Driver: outputs change 1 ns after the clock edge, inputs sampled just
  // before the edge
  clocking drv_cb @(posedge pclk);
    default input #1step output #1;
    output psel, penable, pwrite, paddr, pwdata;
    input  prdata, pready, pslverr;
  endclocking

  // Monitor: samples everything
  clocking mon_cb @(posedge pclk);
    default input #1step;
    input psel, penable, pwrite, paddr, pwdata, prdata, pready, pslverr, presetn;
  endclocking

  modport DRV (clocking drv_cb, output presetn, input pclk);
  modport MON (clocking mon_cb, input pclk, input presetn);

endinterface : apb_if
