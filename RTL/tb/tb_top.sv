//------------------------------------------------------------------------------
// tb_top.sv
// Top-level testbench for the APB-controlled SPI master.
// Author : Ethan
// Plusargs
//   +TEST=<name>        test to run (default test_sanity, see tests.svh)
//   +ITERS=<n>          iterations for test_random (default 60)
//   +VERBOSE            print every APB and SPI transaction
//   +VCD[=<file>]       also write a VCD file (default <test>.vcd)
//   -sv_seed <n>        QuestaSim random seed (vsim option)
//
// Waveforms
//   QuestaSim records native WLF waveforms from run.do ("log -r /*", file set
//   with vsim -wlf). +VCD adds a portable VCD dump for other viewers.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_top;
  import spi_pkg::*;
  import tb_pkg::*;

  //--------------------------------------------------------------------------
  // Clock : 100 MHz PCLK
  //--------------------------------------------------------------------------
  logic pclk = 1'b0;
  always #5ns pclk = ~pclk;

  //--------------------------------------------------------------------------
  // Interfaces and DUT
  //--------------------------------------------------------------------------
  apb_if apb (pclk);
  spi_if spi (pclk);

  assign spi.presetn = apb.presetn;

  apb_spi_master dut (
    .pclk    (pclk),
    .presetn (apb.presetn),
    .psel    (apb.psel),
    .penable (apb.penable),
    .pwrite  (apb.pwrite),
    .paddr   (apb.paddr),
    .pwdata  (apb.pwdata),
    .prdata  (apb.prdata),
    .pready  (apb.pready),
    .pslverr (apb.pslverr),
    .sclk    (spi.sclk),
    .mosi    (spi.mosi),
    .miso    (spi.miso),
    .cs_n    (spi.cs_n),
    .irq     (spi.irq)
  );

  //------------------------------------------------------------------------------
  // Bind the checker into every instance of the DUT
  //------------------------------------------------------------------------------
  bind apb_spi_master apb_spi_sva u_sva (
	.pclk     (pclk),
	.presetn  (presetn),
	.psel     (psel),
	.penable  (penable),
	.pwrite   (pwrite),
	.paddr    (paddr),
	.pwdata   (pwdata),
	.prdata   (prdata),
	.pready   (pready),
	.pslverr  (pslverr),
	.sclk     (sclk),
	.mosi     (mosi),
	.cs_n     (cs_n),
	.irq      (irq),
	.state    (u_fsm.state_q),
	.cfg_cpol (cfg_cpol),
	.cpol_l   (cpol_l),
	.div_l    (div_l),
	.sample   (sample),
	.busy     (busy),
	.int_stat (u_regs.int_stat_q),
	.int_set  (u_regs.int_set),
	.int_en   (u_regs.int_en_q)
  );

  //--------------------------------------------------------------------------
  // Optional VCD dump (QuestaSim WLF waveforms are recorded by run.do)
  //--------------------------------------------------------------------------
  initial begin
    string tname, vcd_file;
    if (!$value$plusargs("TEST=%s", tname)) tname = "test_sanity";
    if ($test$plusargs("VCD")) begin
      if (!$value$plusargs("VCD=%s", vcd_file) || vcd_file == "") vcd_file = {tname, ".vcd"};
      $dumpfile(vcd_file);
      $dumpvars(0, tb_top);
      $display("[tb_top] dumping VCD waveforms to %s", vcd_file);
    end
  end

  //--------------------------------------------------------------------------
  // Test
  //--------------------------------------------------------------------------
  env       e;
  test_base t;
  int       errors;

  string test_name;

  initial begin
    if (!$value$plusargs("TEST=%s", test_name)) test_name = "test_sanity";
    apb.presetn = 1'b0;
    e = new(apb, apb, spi, spi);
    t = create_test(test_name, e, spi);
    if (t == null) $fatal(1, "[tb_top] unknown test '%s'", test_name);

    $display("============================================================");
    $display(" APB SPI master testbench : %s", test_name);
    $display("============================================================");

    e.drv.init();
    e.start();
    t.run();

    e.report();
    errors = e.total_errors() + sva_status_pkg::sva_fail_count;
    $display(" Assertion failures : %0d", sva_status_pkg::sva_fail_count);
    $display("============================================================");
    if (errors == 0) $display(" TEST PASSED : %s", test_name);
    else             $display(" TEST FAILED : %s  (%0d error(s))", test_name, errors);
    $display("============================================================");
    $finish;
  end

  //--------------------------------------------------------------------------
  // Watchdog
  //--------------------------------------------------------------------------
  initial begin
    #50ms;
    $display("============================================================");
    $display(" TEST FAILED : %s  (watchdog timeout)", test_name);
    $display("============================================================");
    $fatal(1, "[tb_top] simulation watchdog expired");
  end

endmodule : tb_top
