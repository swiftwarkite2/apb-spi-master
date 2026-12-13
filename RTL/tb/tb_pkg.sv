//------------------------------------------------------------------------------
// tb_pkg.sv
// Author : Preethi
// Class-based testbench package for the APB-controlled SPI master.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

package tb_pkg;
  import spi_pkg::*;

  `include "tb_types.sv"
  `include "coverage.sv"
  `include "scoreboard.sv"
  `include "apb_agent.sv"
  `include "spi_agent.sv"
  `include "env.sv"
  `include "tests.sv"

endpackage : tb_pkg
