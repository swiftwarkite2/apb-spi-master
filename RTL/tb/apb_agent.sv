//------------------------------------------------------------------------------
// apb_agent.sv : APB master driver and passive APB monitor
// Author : Sreya
//------------------------------------------------------------------------------

//------------------------------------------------------------------------------
// APB master driver (plays the role of the CPU)
//
// xfer() drives one SETUP + ACCESS transfer and waits for PREADY.
//   last = 1 : return the bus to IDLE afterwards (one idle cycle)
//   last = 0 : leave the bus as is so the next xfer() follows back-to-back
//              (the next SETUP phase starts in the very next cycle)
//------------------------------------------------------------------------------
class apb_driver;
  virtual apb_if.DRV vif;
  int unsigned       timeout_cycles = 100;
  realtime           last_sync;           // time of the last clocking event seen

  function new(virtual apb_if.DRV vif);
    this.vif = vif;
  endfunction

  task sync();
    @(vif.drv_cb);
    last_sync = $realtime;
  endtask

  // bus to idle values
  task init();
    vif.drv_cb.psel    <= 1'b0;
    vif.drv_cb.penable <= 1'b0;
    vif.drv_cb.pwrite  <= 1'b0;
    vif.drv_cb.paddr   <= '0;
    vif.drv_cb.pwdata  <= '0;
    sync();
  endtask

  task apply_reset(int cycles = 5);
    vif.presetn = 1'b0;
    init();
    repeat (cycles) sync();
    vif.presetn = 1'b1;
    sync();
  endtask

  task idle(int cycles = 1);
    vif.drv_cb.psel    <= 1'b0;
    vif.drv_cb.penable <= 1'b0;
    repeat (cycles) sync();
  endtask

  task xfer(apb_txn t, bit last = 1);
    // make sure we start right after a clock edge
    if ($realtime != last_sync) sync();

    // SETUP phase
    vif.drv_cb.psel    <= 1'b1;
    vif.drv_cb.penable <= 1'b0;
    vif.drv_cb.pwrite  <= t.write;
    vif.drv_cb.paddr   <= t.addr;
    vif.drv_cb.pwdata  <= t.write ? t.data : 32'h0;
    sync();

    // ACCESS phase
    vif.drv_cb.penable <= 1'b1;
    sync();
    t.wait_cycles = 0;
    while (vif.drv_cb.pready !== 1'b1) begin
      t.wait_cycles++;
      if (t.wait_cycles > timeout_cycles)
        $fatal(1, "[%0t] APB driver: PREADY timeout (%s)", $time, t.sprint());
      sync();
    end
    t.rdata  = vif.drv_cb.prdata;
    t.slverr = vif.drv_cb.pslverr;

    if (last) idle(1);
  endtask

  task write(bit [7:0] addr, bit [31:0] data, output bit slverr, input bit last = 1);
    apb_txn t = new();
    t.write = 1; t.addr = addr; t.data = data;
    xfer(t, last);
    slverr = t.slverr;
  endtask

  task read(bit [7:0] addr, output bit [31:0] data, output bit slverr, input bit last = 1);
    apb_txn t = new();
    t.write = 0; t.addr = addr; t.data = '0;
    xfer(t, last);
    data   = t.rdata;
    slverr = t.slverr;
  endtask
endclass : apb_driver

//------------------------------------------------------------------------------
// APB monitor : reports every completed transfer to the scoreboard/coverage
//------------------------------------------------------------------------------
class apb_monitor;
  virtual apb_if.MON vif;
  scoreboard         sb;
  coverage           cov;
  int unsigned       waits;

  function new(virtual apb_if.MON vif, scoreboard sb, coverage cov);
    this.vif = vif; this.sb = sb; this.cov = cov;
  endfunction

  task run();
    waits = 0;
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.presetn !== 1'b1) begin
        waits = 0;
        continue;
      end
      if (vif.mon_cb.psel === 1'b1 && vif.mon_cb.penable === 1'b1) begin
        if (vif.mon_cb.pready === 1'b1) begin
          apb_txn t = new();
          t.write       = vif.mon_cb.pwrite;
          t.addr        = vif.mon_cb.paddr;
          t.data        = vif.mon_cb.pwdata;
          t.rdata       = vif.mon_cb.prdata;
          t.slverr      = vif.mon_cb.pslverr;
          t.wait_cycles = waits;
          waits = 0;
          // sample FIFO coverage with the level before the access
          if (t.write && t.addr == ADDR_TXDATA)
            cov.cg_fifo.sample(sb.exp_tx.size(), 0, 1);
          if (!t.write && t.addr == ADDR_RXDATA)
            cov.cg_fifo.sample(0, sb.exp_rx.size(), 0);
		  if (!t.write && t.addr == ADDR_INT_STAT && !t.slverr)
		  	cov.cg_int.sample(5'(t.rdata), 5'(sb.int_en), |(t.rdata[4:0] & sb.int_en[4:0]));
          sb.apb_observed(t);
          cov.sample_apb(t);
        end else begin
          waits++;
        end
      end
    end
  endtask
endclass : apb_monitor
