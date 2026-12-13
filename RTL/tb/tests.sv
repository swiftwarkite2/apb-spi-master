//------------------------------------------------------------------------------
// tests.sv : test library
// Author : Sreya
//  test_sanity          one 8-bit mode-0 transfer, read back
//  test_reset           reset values of every register and pin
//  test_reg_rw          read/write patterns on RW registers, RO/WO/W1C rules
//  test_apb_errors      PSLVERR: unmapped, misaligned, TX overflow,
//                       RX underflow; no side effects from errored accesses
//  test_modes           all CPOL/CPHA modes x 8/16/32/reserved word length
//                       x MSB/LSB first x data patterns
//  test_clkdiv          SCLK divider 0 (fastest) .. 1000, timing checked
//  test_burst           8-word bursts (CS held low), FIFO full/empty flags
//  test_rx_overflow     stream more words than the RX FIFO holds
//  test_flush           TX/RX flush, transmit after flush
//  test_cfg_change_busy CTRL/CLKDIV written mid-burst only affect next frame
//  test_enable_toggle   EN cleared mid-burst: current word finishes, rest wait
//  test_interrupts      every interrupt source, masking, W1C, irq pin
//  test_loopback        internal MOSI->MISO loopback in every mode
//  test_chip_select     each of the 4 chip selects
//  test_b2b_apb         back-to-back APB transfers incl. wait states, errors
//  test_reset_mid       reset in the middle of a transfer, then recovery
//  test_random          constrained-random configs, data, bursts, errors
//  test_reset_states    checking every possible state of setup, hold and recovery
//------------------------------------------------------------------------------

class test_base;
  string             name;
  env                e;
  virtual spi_if.MON pins;

  function new(string name, env e, virtual spi_if.MON pins);
    this.name = name; this.e = e; this.pins = pins;
  endfunction

  //--------------------------------------------------------------------------
  // checks
  //--------------------------------------------------------------------------
  function void terr(string msg);
    e.sb.errors++;
    $display("[%0t] ERROR (%s): %s", $time, name, msg);
  endfunction

  function void tcheck(bit cond, string msg);
    e.sb.checks++;
    if (!cond) terr(msg);
  endfunction

  function void info(string msg);
    $display("[%0t] %s: %s", $time, name, msg);
  endfunction

  //--------------------------------------------------------------------------
  // register access helpers
  //--------------------------------------------------------------------------
  task wr(bit [7:0] a, bit [31:0] d, bit exp_err = 0, bit last = 1);
    bit se;
    e.drv.write(a, d, se, last);
    tcheck(se == exp_err, $sformatf("write %s=0x%08h: PSLVERR=%0b expected %0b",
                                    addr2str(a), d, se, exp_err));
  endtask

  task rd(bit [7:0] a, output bit [31:0] d, input bit exp_err = 0, input bit last = 1);
    bit se;
    e.drv.read(a, d, se, last);
    tcheck(se == exp_err, $sformatf("read %s: PSLVERR=%0b expected %0b",
                                    addr2str(a), se, exp_err));
  endtask

  task rd_check(bit [7:0] a, bit [31:0] exp, bit [31:0] mask = '1);
    bit [31:0] d;
    rd(a, d);
    tcheck((d & mask) == (exp & mask),
           $sformatf("%s read 0x%08h expected 0x%08h (mask 0x%08h)",
                     addr2str(a), d, exp, mask));
  endtask

  function bit [31:0] mk_ctrl(bit en, bit cpol, bit cpha, bit lsb = 0,
                              bit [1:0] wlen = WLEN_8, int cs = 0, bit loopback = 0);
    bit [31:0] c = '0;
    c[CTRL_EN]        = en;
    c[CTRL_CPOL]      = cpol;
    c[CTRL_CPHA]      = cpha;
    c[CTRL_LSB]       = lsb;
    c[CTRL_WLEN +: 2] = wlen;
    c[CTRL_CS   +: 2] = 2'(cs);
    c[CTRL_LOOP]      = loopback;
    return c;
  endfunction

  task configure(bit en, bit cpol, bit cpha, bit lsb = 0, bit [1:0] wlen = WLEN_8,
                 int cs = 0, bit loopback = 0, int div = 1);
    wr(ADDR_CLKDIV, 32'(div));
    wr(ADDR_CTRL, mk_ctrl(en, cpol, cpha, lsb, wlen, cs, loopback));
  endtask

  task get_status(output bit [31:0] s);
    rd(ADDR_STATUS, s);
  endtask

  // write one TX word, waiting for room in the TX FIFO first
  task send(bit [31:0] w);
    bit [31:0] s;
    get_status(s);
    while (s[STAT_TX_FULL]) begin
      e.drv.idle(4);
      get_status(s);
    end
    wr(ADDR_TXDATA, w);
  endtask

  // wait until the engine is idle and (if enabled) the TX FIFO is drained
  task wait_idle(int max_polls = 100000);
    bit [31:0] s;
    int        n = 0;
    forever begin
      get_status(s);
      if (!s[STAT_BUSY] && (s[STAT_TX_EMPTY] || !e.sb.ctrl[CTRL_EN])) break;
      if (++n > max_polls) begin
        terr("timeout waiting for the engine to go idle");
        break;
      end
      e.drv.idle(8);
    end
  endtask

  // read every word in the RX FIFO (the scoreboard checks the data)
  task drain_rx();
    bit [31:0] s, d;
    get_status(s);
    repeat (int'(s[STAT_RX_LVL +: 4])) rd(ADDR_RXDATA, d);
    get_status(s);
    tcheck(s[STAT_RX_EMPTY], "RX FIFO not empty after drain");
  endtask

  task clear_int(bit [4:0] bits = 5'h1F);
    wr(ADDR_INT_STAT, 32'(bits));
  endtask

  task wait_cycles(int n);
    e.drv.idle(n);
  endtask

  task reset_dut();
    e.drv.apply_reset();
    e.sb.reset();
  endtask

  //--------------------------------------------------------------------------
  virtual task body();
  endtask

  task run();
    info("starting");
    reset_dut();
    body();
    wait_idle();
    e.sb.final_check();
    info("finished");
  endtask
endclass : test_base

//==============================================================================
class test_sanity extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    e.slv.resp_q.push_back(32'h3C);
    configure(1, 0, 0, 0, WLEN_8, 0, 0, 1);
    wr(ADDR_TXDATA, 32'hA5);
    wait_idle();
    rd_check(ADDR_STATUS, 32'h0000_1002, 32'h0000_FF1F);   // RX level 1, TX empty
    rd_check(ADDR_RXDATA, 32'h3C);
  endtask
endclass

//==============================================================================
class test_reset extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] d;
    tcheck(pins.cs_n === '1,  "cs_n not all high after reset");
    tcheck(pins.sclk === 1'b0, "sclk not low after reset");
    tcheck(pins.mosi === 1'b0, "mosi not low after reset");
    tcheck(pins.irq  === 1'b0, "irq not low after reset");
    rd_check(ADDR_CTRL,     32'h0);
    rd_check(ADDR_CLKDIV,   32'(CLKDIV_RESET));
    rd_check(ADDR_STATUS,   STATUS_RESET);
    rd_check(ADDR_TXDATA,   32'h0);
    rd_check(ADDR_INT_EN,   32'h0);
    rd_check(ADDR_INT_STAT, 32'h0);
    // RX FIFO empty after reset: read gives PSLVERR and 0
    rd(ADDR_RXDATA, d, 1);
    tcheck(d == 0, "RXDATA read on empty FIFO returned non-zero");
    rd_check(ADDR_INT_STAT, 32'(1 << INT_RXUNF));
    tcheck(pins.irq === 1'b0, "irq asserted while INT_EN = 0");
  endtask
endclass

//==============================================================================
class test_reg_rw extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] pats[$] = '{32'h0, 32'hFFFF_FFFF, 32'hAAAA_AAAA, 32'h5555_5555};
    for (int i = 0; i < 32; i++) pats.push_back(32'h1 << i);           // walking 1
    for (int i = 0; i < 32; i++) pats.push_back(~(32'h1 << i));        // walking 0

    // RW registers (EN bit masked off so nothing starts; flush bits read as 0)
    foreach (pats[i]) begin
      wr(ADDR_CTRL, pats[i] & ~32'(1 << CTRL_EN));
      rd_check(ADDR_CTRL, pats[i] & CTRL_RW_MASK & ~32'(1 << CTRL_EN));
      wr(ADDR_CLKDIV, pats[i]);
      rd_check(ADDR_CLKDIV, pats[i] & CLKDIV_MASK);
      wr(ADDR_INT_EN, pats[i]);
      rd_check(ADDR_INT_EN, pats[i] & INT_MASK);
    end
    wr(ADDR_CTRL, 0);
    wr(ADDR_CLKDIV, 32'(CLKDIV_RESET));
    wr(ADDR_INT_EN, 0);

    // EN bit alone with an empty TX FIFO: no transfer starts
    wr(ADDR_CTRL, 32'(1 << CTRL_EN));
    rd_check(ADDR_CTRL, 32'(1 << CTRL_EN));
    wait_cycles(20);
    rd_check(ADDR_STATUS, STATUS_RESET);
    wr(ADDR_CTRL, 0);

    // read-only registers ignore writes (no error)
    wr(ADDR_STATUS, 32'hFFFF_FFFF);
    rd_check(ADDR_STATUS, STATUS_RESET);
    wr(ADDR_RXDATA, 32'h1234_5678);
    rd_check(ADDR_STATUS, STATUS_RESET);

    // W1C register: writing 1s when nothing is pending leaves it at 0
    wr(ADDR_INT_STAT, 32'hFFFF_FFFF);
    rd_check(ADDR_INT_STAT, 0);

    // TXDATA is write-only: the write lands in the FIFO, reads return 0
    wr(ADDR_TXDATA, 32'hCAFE_F00D);
    rd_check(ADDR_TXDATA, 0);
    rd_check(ADDR_STATUS, 32'h0000_0108, 32'h0000_FF1F);   // TX level 1
    wr(ADDR_CTRL, 32'(1 << CTRL_TXFLUSH));
    rd_check(ADDR_STATUS, STATUS_RESET);
    rd_check(ADDR_CTRL, 0);                                  // flush self-clears
  endtask
endclass

//==============================================================================
class test_apb_errors extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [7:0]  bad[$] = '{8'h1C, 8'h20, 8'h40, 8'h80, 8'hFC,            // unmapped
                          8'h01, 8'h02, 8'h03, 8'h05, 8'h0D, 8'h13, 8'h1B}; // misaligned
    bit [31:0] d;

    foreach (bad[i]) begin
      rd(bad[i], d, 1);
      tcheck(d == 0, $sformatf("errored read of 0x%02h returned 0x%08h", bad[i], d));
      wr(bad[i], 32'hFFFF_FFFF, 1);
    end
    // errored writes must not modify any register (0x01 must not hit CTRL...)
    rd_check(ADDR_CTRL,     0);
    rd_check(ADDR_CLKDIV,   32'(CLKDIV_RESET));
    rd_check(ADDR_INT_EN,   0);
    rd_check(ADDR_INT_STAT, 0);
    rd_check(ADDR_STATUS,   STATUS_RESET);

    // RX underflow
    rd(ADDR_RXDATA, d, 1);
    tcheck(d == 0, "RX underflow read returned data");
    rd_check(ADDR_INT_STAT, 32'(1 << INT_RXUNF));

    // TX overflow (engine disabled so the FIFO cannot drain)
    configure(0, 0, 0);
    for (int i = 0; i < FIFO_DEPTH; i++) wr(ADDR_TXDATA, 32'h100 + i);
    rd_check(ADDR_STATUS, 32'h0000_0804, 32'h0000_FF07);     // TX full, level 8
    wr(ADDR_TXDATA, 32'hBAD0_0001, 1);
    wr(ADDR_TXDATA, 32'hBAD0_0002, 1);
    rd_check(ADDR_INT_STAT, 32'((1 << INT_RXUNF) | (1 << INT_TXOVF)));
    rd_check(ADDR_STATUS, 32'h0000_0804, 32'h0000_FF07);     // still 8, data dropped

    // partial W1C: clear only RXUNF
    clear_int(5'(1 << INT_RXUNF));
    rd_check(ADDR_INT_STAT, 32'(1 << INT_TXOVF));
    // writing 0 clears nothing
    wr(ADDR_INT_STAT, 0);
    rd_check(ADDR_INT_STAT, 32'(1 << INT_TXOVF));
    clear_int();
    rd_check(ADDR_INT_STAT, 0);

    // the 8 good words are transmitted in order once enabled
    configure(1, 0, 0);
    wait_idle();
    drain_rx();
  endtask
endclass

//==============================================================================
class test_modes extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] data[$] = '{32'hA5A5_A5A5, 32'h0000_0000, 32'hFFFF_FFFF,
                           32'h8000_0001, 32'h5555_5555, 32'h1234_5678};
    int k = 0;
    for (int w = 0; w < 4; w++)
      for (int m = 0; m < 4; m++)
        for (int l = 0; l < 2; l++) begin
          configure(1, m[1], m[0], l[0], 2'(w), 0, 0, 1);
          info($sformatf("mode %0d wlen=%0d %s", m, wlen_bits(2'(w)), l ? "LSB" : "MSB"));
          repeat (2) begin
            e.slv.resp_q.push_back(~data[k % data.size()] ^ 32'h0F0F_0F0F);
            send(data[k % data.size()] ^ (k > 5 ? $urandom() : 0));
            k++;
          end
          wait_idle();
          drain_rx();
        end
  endtask
endclass

//==============================================================================
class test_clkdiv extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    int divs[$] = '{0, 1, 2, 5, 15, 255, 256, 1000};
    foreach (divs[i])
      for (int m = 0; m < 4; m ++) begin          // mode 0 and mode 3
        info($sformatf("DIV=%0d mode %0d", divs[i], m));
        configure(0, m[1], m[0], 0, WLEN_8, 0, 0, divs[i]);
        wr(ADDR_TXDATA, $urandom());
        wr(ADDR_TXDATA, $urandom());
        wr(ADDR_CTRL, mk_ctrl(1, m[1], m[0]));      // start both as one burst
        wait_idle();
        drain_rx();
      end

	//-------------------added for coverage
	configure(1, 0, 0, 0, WLEN_8, 0, 0, 16'hFFFF);
	send($urandom());
	wait_idle(300000);          // ~3.3M cycles of budget
	drain_rx();

	configure(1, 0, 0, 0, WLEN_8, 0, 0, 2);   // small divider -> high bits fall back to 0
	send($urandom());
	wait_idle();
	drain_rx();
	//--------------------
  endtask
endclass

//==============================================================================
class test_burst extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] s;
    for (int w = 0; w < 3; w++) begin
      configure(0, w[0], w[1], 0, 2'(w), 1, 0, 2);
      for (int i = 0; i < FIFO_DEPTH; i++) wr(ADDR_TXDATA, $urandom());
      rd_check(ADDR_STATUS, 32'h0000_080C, 32'h0000_FF1F);    // TX full, RX empty
      wr(ADDR_CTRL, mk_ctrl(1, w[0], w[1], 0, 2'(w), 1));
      // busy and CS low while bursting
      wait_cycles(10);
      get_status(s);
      tcheck(s[STAT_BUSY], "BUSY not set during burst");
      tcheck(pins.cs_n === 4'b1101, $sformatf("CS1 not selected: cs_n=%b", pins.cs_n));
      wait_idle();
      tcheck(e.sb.last_frame_words == FIFO_DEPTH,
             $sformatf("burst of %0d words split into frames (last frame %0d words)",
                       FIFO_DEPTH, e.sb.last_frame_words));
      rd_check(ADDR_STATUS, 32'h0000_8012, 32'h0000_FF1F);    // RX full, TX empty
      drain_rx();
      rd_check(ADDR_STATUS, STATUS_RESET);
    end
  endtask
endclass

//==============================================================================
class test_rx_overflow extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] d;
    int        drop0 = e.sb.rx_dropped;
    configure(1, 1, 0, 0, WLEN_16, 0, 0, 2);
    for (int i = 0; i < 12; i++) send(32'hAB00 + i);
    wait_idle();
    tcheck(e.sb.rx_dropped - drop0 == 4,
           $sformatf("expected 4 dropped words, model dropped %0d", e.sb.rx_dropped - drop0));
    rd_check(ADDR_STATUS, 32'h0000_8012, 32'h0000_FF1F);      // RX full
    rd_check(ADDR_INT_STAT, 32'(1 << INT_RXOVF), 32'(1 << INT_RXOVF));
    drain_rx();                                               // first 8 words
    rd(ADDR_RXDATA, d, 1);                                    // now empty
    clear_int();
    // RX FIFO works normally again
    send(32'h1111);
    wait_idle();
    drain_rx();
    rd_check(ADDR_INT_STAT, 0, 32'(1 << INT_RXOVF));
  endtask
endclass

//==============================================================================
class test_flush extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] d;
    int        w0;
    // TX flush with the engine disabled
    configure(0, 0, 0);
    for (int i = 0; i < 5; i++) wr(ADDR_TXDATA, 32'hF0 + i);
    rd_check(ADDR_STATUS, 32'h0000_0500, 32'h0000_0F00);      // TX level 5
    wr(ADDR_CTRL, mk_ctrl(0, 0, 0) | 32'(1 << CTRL_TXFLUSH));
    rd_check(ADDR_STATUS, STATUS_RESET);
    w0 = e.sb.spi_words;
    configure(1, 0, 0);
    wait_cycles(50);
    tcheck(e.sb.spi_words == w0, "words transmitted after TX flush");
    rd_check(ADDR_STATUS, STATUS_RESET);

    // only new words go out after a flush
    send(32'h77); send(32'h88);
    wait_idle();

    // RX flush
    send(32'h99);
    wait_idle();
    rd_check(ADDR_STATUS, 32'h0000_3000, 32'h0000_F000);      // RX level 3
    wr(ADDR_CTRL, mk_ctrl(1, 0, 0) | 32'(1 << CTRL_RXFLUSH));
    rd_check(ADDR_STATUS, STATUS_RESET);
    rd(ADDR_RXDATA, d, 1);

    // both flushes together
    configure(0, 0, 0);
    wr(ADDR_TXDATA, 32'h1);
    wr(ADDR_CTRL, 32'((1 << CTRL_TXFLUSH) | (1 << CTRL_RXFLUSH)));
    rd_check(ADDR_STATUS, STATUS_RESET);
  endtask
endclass

//==============================================================================
class test_cfg_change_busy extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    configure(0, 0, 0, 0, WLEN_32, 0, 0, 7);
    for (int i = 0; i < 3; i++) wr(ADDR_TXDATA, 32'hDEAD_0000 + i);
    wr(ADDR_CTRL, mk_ctrl(1, 0, 0, 0, WLEN_32, 0));
    wait (pins.cs_n !== 4'hF);
    wait_cycles(40);
    // change everything while the 32-bit mode-0 burst is running
    wr(ADDR_CLKDIV, 1);
    wr(ADDR_CTRL, mk_ctrl(1, 1, 1, 1, WLEN_8, 2));
    tcheck(pins.cs_n === 4'b1110, "chip select changed in the middle of a burst");
    wait_idle();
    tcheck(e.sb.last_frame_words == 3, "burst was interrupted by the config change");
    // the next frame uses the new configuration
    send(32'h5A); send(32'hC3);
    wait (pins.cs_n !== 4'hF);
    tcheck(pins.cs_n === 4'b1011, "new frame did not use CS2");
    wait_idle();
    drain_rx();
  endtask
endclass

//==============================================================================
class test_enable_toggle extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    int        w0, k;
    bit [31:0] s;
    configure(0, 0, 1, 0, WLEN_16, 3, 0, 4);
    for (int i = 0; i < 6; i++) wr(ADDR_TXDATA, 32'h6000 + i);
    w0 = e.sb.spi_words;
    wr(ADDR_CTRL, mk_ctrl(1, 0, 1, 0, WLEN_16, 3));
    while (e.sb.spi_words < w0 + 1) wait_cycles(1);
    wait_cycles(30);                                 // in the middle of word 2
    wr(ADDR_CTRL, mk_ctrl(0, 0, 1, 0, WLEN_16, 3));  // disable
    wait_idle();
    k = e.sb.spi_words - w0;
    tcheck(k >= 1 && k <= 3, $sformatf("%0d words sent before stop", k));
    tcheck(pins.cs_n === 4'hF, "CS not released after disable");
    get_status(s);                                   // scoreboard checks TX level
    tcheck(s[STAT_TX_LVL +: 4] == 6 - k,
           $sformatf("TX level %0d, expected %0d", s[STAT_TX_LVL +: 4], 6 - k));
    wait_cycles(100);
    tcheck(e.sb.spi_words - w0 == k, "words sent while disabled");
    // re-enable: the remaining words go out in order
    wr(ADDR_CTRL, mk_ctrl(1, 0, 1, 0, WLEN_16, 3));
    wait_idle();
    tcheck(e.sb.spi_words - w0 == 6, "not all words sent after re-enable");
    drain_rx();
  endtask
endclass

//==============================================================================
class test_interrupts extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction

  task expect_irq(bit v, string why);
    wait_cycles(1);
    tcheck(pins.irq === v, $sformatf("irq=%b expected %0b (%s)", pins.irq, v, why));
  endtask

  virtual task body();
    bit [31:0] d;
    int        w0;
    configure(1, 0, 0, 0, WLEN_8, 0, 0, 1);

    // events set INT_STAT even when masked; irq stays low
    send(32'h11);
    wait_idle();
    rd_check(ADDR_INT_STAT, 32'((1 << INT_DONE) | (1 << INT_IDLE)));
    expect_irq(0, "all masked");

    // DONE
    wr(ADDR_INT_EN, 32'(1 << INT_DONE));
    expect_irq(1, "DONE enabled and pending");
    clear_int(5'(1 << INT_IDLE));
    expect_irq(1, "clearing another bit keeps DONE");
    clear_int(5'(1 << INT_DONE));
    expect_irq(0, "DONE cleared");
    rd_check(ADDR_INT_STAT, 0);

    // IDLE
    wr(ADDR_INT_EN, 32'(1 << INT_IDLE));
    send(32'h22);
    wait_idle();
    expect_irq(1, "IDLE");
    clear_int();
    expect_irq(0, "IDLE cleared");

    // TXOVF
    wr(ADDR_INT_EN, 32'(1 << INT_TXOVF));
    configure(0, 0, 0);
    for (int i = 0; i < FIFO_DEPTH; i++) wr(ADDR_TXDATA, i);
    expect_irq(0, "TX full but not overflowed");
    wr(ADDR_TXDATA, 32'hEE, 1);
    expect_irq(1, "TXOVF");
    wr(ADDR_CTRL, 32'(1 << CTRL_TXFLUSH));
    clear_int();
    expect_irq(0, "TXOVF cleared");

    // RXOVF
    drain_rx();
    wr(ADDR_INT_EN, 32'(1 << INT_RXOVF));
    configure(1, 0, 0);
    for (int i = 0; i < FIFO_DEPTH + 1; i++) send(32'h30 + i);
    wait_idle();
    expect_irq(1, "RXOVF");
    drain_rx();
    clear_int();
    expect_irq(0, "RXOVF cleared");

    // RXUNF
    wr(ADDR_INT_EN, 32'(1 << INT_RXUNF));
    rd(ADDR_RXDATA, d, 1);
    expect_irq(1, "RXUNF");
    clear_int();
    expect_irq(0, "RXUNF cleared");

    // all enabled, then masking a pending source
    wr(ADDR_INT_EN, INT_MASK);
    send(32'h44);
    wait_idle();
    expect_irq(1, "DONE/IDLE with all enabled");
    wr(ADDR_INT_EN, 0);
    expect_irq(0, "pending but masked");
    rd(ADDR_INT_STAT, d);
    //e.cov.cg_int.sample(5'(d), 0, pins.irq);
    wr(ADDR_INT_EN, INT_MASK);
    expect_irq(1, "unmasked again");
    rd(ADDR_INT_STAT, d);
    //e.cov.cg_int.sample(5'(d), 5'h1F, pins.irq);
    clear_int();
    expect_irq(0, "all cleared");
    drain_rx();

    // W1C racing with new events: keep clearing DONE back-to-back while a
    // fast burst runs; a DONE event in the same cycle as the clear must win
    // (checked by assertion IN2 and by the final read below)
    configure(0, 0, 0, 0, WLEN_8, 0, 0, 0);
    for (int i = 0; i < FIFO_DEPTH; i++) wr(ADDR_TXDATA, 32'hC0 + i);
    w0 = e.sb.spi_words;
    wr(ADDR_CTRL, mk_ctrl(1, 0, 0), 0, 0);
    // clear every 2-3 cycles so the clears drift across the DONE event slots
    for (int n = 0; e.sb.spi_words < w0 + FIFO_DEPTH - 1; n++)   // until word 7 done
      wr(ADDR_INT_STAT, 32'(1 << INT_DONE), 0, (n % 3) == 2);
    wr(ADDR_INT_STAT, 0);
    wait_idle();
    // the last word's DONE fires after the last clear, so DONE must be set
    rd_check(ADDR_INT_STAT, 32'(1 << INT_DONE), 32'(1 << INT_DONE));
    drain_rx();
  endtask
endclass

//==============================================================================
class test_loopback extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    for (int m = 0; m < 4; m++)
      for (int w = 0; w < 3; w++) begin
        configure(1, m[1], m[0], m[0] ^ w[0], 2'(w), m, 1, 1);
        send($urandom()); send($urandom());
        wait_idle();
        drain_rx();      // scoreboard expects RX == MOSI, slave MISO ignored
      end
  endtask
endclass

//==============================================================================
class test_chip_select extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    for (int cs = 0; cs < NUM_CS; cs++) begin
      configure(1, 0, 0, 0, WLEN_8, cs, 0, 1);
      send($urandom()); send($urandom());
      wait (pins.cs_n !== 4'hF);
      tcheck(pins.cs_n === ~(4'b1 << cs), $sformatf("cs_n=%b for CS%0d", pins.cs_n, cs));
      wait_idle();
      drain_rx();
    end
  endtask
endclass

//==============================================================================
class test_b2b_apb extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    bit [31:0] d;
    // back-to-back writes, no idle cycle between transfers
    wr(ADDR_CLKDIV, 2,               0, 0);
    wr(ADDR_INT_EN, INT_MASK,        0, 0);
    wr(ADDR_CTRL,   mk_ctrl(0, 1, 1, 0, WLEN_16), 0, 0);
    wr(8'h24,       32'hFFFF,        1, 0);    // error in the middle
    for (int i = 0; i < 4; i++) wr(ADDR_TXDATA, 32'hB2B0 + i, 0, 0);
    wr(ADDR_INT_STAT, INT_MASK,      0, 1);
    // back-to-back reads
    rd(ADDR_CTRL, d, 0, 0);
    rd(ADDR_CLKDIV, d, 0, 0);
    rd(ADDR_STATUS, d, 0, 0);
    rd(ADDR_INT_EN, d, 0, 0);
    rd(ADDR_TXDATA, d, 0, 1);
    // run, then back-to-back RXDATA reads (each with a wait state)
    wr(ADDR_CTRL, mk_ctrl(1, 1, 1, 0, WLEN_16));
    wait_idle();
    rd(ADDR_RXDATA, d, 0, 0);
    rd(ADDR_RXDATA, d, 0, 0);
    rd(ADDR_STATUS, d, 0, 0);
    rd(ADDR_RXDATA, d, 0, 0);
    rd(ADDR_RXDATA, d, 0, 0);
    rd(ADDR_RXDATA, d, 1, 1);                  // empty -> error
    // reads while a transfer is in progress
    send(32'h1357);
    rd_check(ADDR_STATUS, 32'(1 << STAT_BUSY), 32'(1 << STAT_BUSY));
    wait_idle();
    drain_rx();
  endtask
endclass

//==============================================================================
class test_reset_mid extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    configure(1, 1, 0, 0, WLEN_32, 2, 0, 20);
    wr(ADDR_INT_EN, INT_MASK);
    for (int i = 0; i < 4; i++) wr(ADDR_TXDATA, $urandom());
    wait (pins.cs_n !== 4'hF);
    wait_cycles(300);                                // well inside word 1
    info("applying reset in the middle of a transfer");
    reset_dut();
    tcheck(pins.cs_n === 4'hF,  "cs_n not released by reset");
    tcheck(pins.sclk === 1'b0,  "sclk not reset");
    tcheck(pins.mosi === 1'b0,  "mosi not reset");
    tcheck(pins.irq  === 1'b0,  "irq not reset");
    rd_check(ADDR_CTRL,     0);
    rd_check(ADDR_CLKDIV,   32'(CLKDIV_RESET));
    rd_check(ADDR_STATUS,   STATUS_RESET);
    rd_check(ADDR_INT_EN,   0);
    rd_check(ADDR_INT_STAT, 0);
    // recovery
    configure(1, 0, 1, 1, WLEN_16, 1, 0, 1);
    send(32'hAAAA); send(32'h0F0F);
    wait_idle();
    drain_rx();
  endtask
endclass

//==============================================================================
class test_random extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction

  function bit [31:0] rand_data();
    bit [31:0] d;
    randcase
      1: d = 32'h0;
      1: d = 32'hFFFF_FFFF;
      1: d = 32'hAAAA_AAAA;
      1: d = 32'h5555_5555;
      6: d = $urandom();
    endcase
    return d;
  endfunction

  virtual task body();
    spi_rand_cfg rc = new();
    int          iters = 60;
    bit [31:0]   d;
    void'($value$plusargs("ITERS=%d", iters));
    for (int it = 0; it < iters; it++) begin
      if (!rc.randomize()) terr("randomize() failed");
      info($sformatf("iteration %0d: %0d word(s), %s", it, rc.nwords,
                     cfg2str(decode_cfg(rc.ctrl_word(), 32'(rc.div)))));
      wr(ADDR_CLKDIV, 32'(rc.div));
      wr(ADDR_CTRL, rc.ctrl_word());
      // occasional illegal access
      if ($urandom_range(0, 9) == 0) begin
        bit [7:0] a = $urandom_range(0, 1) ? 8'(8'h1C + 4 * $urandom_range(0, 50))
                                           : 8'(($urandom_range(0, 6) << 2) | $urandom_range(1, 3));
        if ($urandom_range(0, 1)) rd(a, d, 1); else wr(a, $urandom(), 1);
      end
      for (int w = 0; w < rc.nwords; w++) begin
        send(rand_data());
        if ($urandom_range(0, 3) == 0) wait_cycles($urandom_range(1, 40));
      end
      wait_idle();
      // usually read the RX FIFO back, sometimes leave it (forces overflow)
      if ($urandom_range(0, 9) < 7) drain_rx();
      // occasional RX flush
      if ($urandom_range(0, 9) == 0) wr(ADDR_CTRL, rc.ctrl_word() | 32'(1 << CTRL_RXFLUSH));
    end
    drain_rx();
  endtask
endclass

//==============================================================================
class test_reset_states extends test_base;
  function new(string n, env e, virtual spi_if.MON p); super.new(n, e, p); endfunction
  virtual task body();
    int w0;
    // S_SETUP lasts DIV+1 cycles after CS falls -> reset inside it
    configure(1, 0, 0, 0, WLEN_8, 0, 0, 200);
    send(32'h5A);
    wait (pins.cs_n !== 4'hF);
    wait_cycles(50);                       // still in SETUP (201 cycles long)
    reset_dut();

    // S_HOLD lasts DIV+1 cycles after the last SCLK edge -> reset inside it
    configure(1, 0, 0, 0, WLEN_8, 0, 0, 200);
    w0 = e.sb.spi_words;
    send(32'hA5);
    while (e.sb.spi_words == w0) wait_cycles(1);  // last bit sampled (rising edge)
    wait (pins.sclk === 1'b0);                    // last falling edge -> XFER ends
    wait_cycles(50);                              // inside S_HOLD (201 cycles long)
    reset_dut();

    // recovery check
    configure(1, 0, 0, 0, WLEN_8, 0, 0, 1);
    send(32'h3C);
    wait_idle();
    drain_rx();
  endtask
endclass

//==============================================================================
// Test factory
//==============================================================================
function automatic test_base create_test(string name, env e, virtual spi_if.MON p);
  case (name)
    "test_sanity":          begin test_sanity          t = new(name, e, p); return t; end
    "test_reset":           begin test_reset           t = new(name, e, p); return t; end
    "test_reg_rw":          begin test_reg_rw          t = new(name, e, p); return t; end
    "test_apb_errors":      begin test_apb_errors      t = new(name, e, p); return t; end
    "test_modes":           begin test_modes           t = new(name, e, p); return t; end
    "test_clkdiv":          begin test_clkdiv          t = new(name, e, p); return t; end
    "test_burst":           begin test_burst           t = new(name, e, p); return t; end
    "test_rx_overflow":     begin test_rx_overflow     t = new(name, e, p); return t; end
    "test_flush":           begin test_flush           t = new(name, e, p); return t; end
    "test_cfg_change_busy": begin test_cfg_change_busy t = new(name, e, p); return t; end
    "test_enable_toggle":   begin test_enable_toggle   t = new(name, e, p); return t; end
    "test_interrupts":      begin test_interrupts      t = new(name, e, p); return t; end
    "test_loopback":        begin test_loopback        t = new(name, e, p); return t; end
    "test_chip_select":     begin test_chip_select     t = new(name, e, p); return t; end
    "test_b2b_apb":         begin test_b2b_apb         t = new(name, e, p); return t; end
    "test_reset_mid":       begin test_reset_mid       t = new(name, e, p); return t; end
    "test_random":          begin test_random          t = new(name, e, p); return t; end
	  "test_reset_states":    begin test_reset_states    t = new(name, e, p); return t; end
    default:                return null;
  endcase
endfunction
