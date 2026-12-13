//------------------------------------------------------------------------------
// filelist.f : compile order for QuestaSim vlog (paths relative to the SIM directory)
//------------------------------------------------------------------------------
+incdir+../RTL/tb

// ---- design (RTL) ----
../RTL/spi_pkg.sv
../RTL/sync_fifo.sv
../RTL/apb_regs.sv
../RTL/spi_clk_gen.sv
../RTL/spi_shifter.sv
../RTL/spi_ctrl_fsm.sv
../RTL/apb_spi_master.sv

// ---- testbench ----
../RTL/tb/apb_if.sv
../RTL/tb/spi_if.sv
../RTL/tb/tb_pkg.sv
../RTL/tb/apb_spi_sva.sv
../RTL/tb/tb_top.sv
