//------------------------------------------------------------------------------
// scoreboard.sv : reference model + checker
// Author : Ethan
// The scoreboard predicts the DUT from what the two passive monitors see:
//   * APB monitor  -> register writes/reads, TXDATA pushes, RXDATA pops
//   * SPI monitor  -> every word that actually went over the SPI pins
//
// Checks
//   1. Every word written to TXDATA (without PSLVERR) appears on MOSI, in
//      order, masked to the frame word length.
//   2. Every word received on MISO (or MOSI in loopback) is returned by
//      RXDATA in order; words received while the RX FIFO is full are
//      dropped (RX overflow).
//   3. CTRL / CLKDIV / INT_EN read back what was written (masked).
//   4. PSLVERR on unmapped / misaligned addresses, RXDATA read when empty,
//      TXDATA write when full (checked whenever the FIFO level is certain).
//   5. Reads of TXDATA return 0; reads of errored accesses return 0.
//   6. STATUS RX level/flags whenever no frame is in progress, and TX
//      level/flags whenever the engine is disabled and idle.
//   7. The chip select used by every frame matches CTRL.CS.
//------------------------------------------------------------------------------
class scoreboard;

  // predicted registers
  bit [31:0] ctrl;
  bit [31:0] clkdiv;
  bit [31:0] int_en;

  // predicted FIFOs
  bit [31:0] exp_tx[$];
  bit [31:0] exp_rx[$];

  // frame state (updated by the SPI monitor)
  bit        frame_active;
  spi_cfg_t  cur_cfg;
  int        frames;
  int        last_frame_words;

  // statistics
  int        errors;
  int        checks;
  int        apb_count;
  int        spi_words;
  int        rx_dropped;     // predicted RX overflow drops
  int        tx_rejected;    // TXDATA writes rejected with PSLVERR
  bit        verbose;

  function new();
    reset();
    errors = 0; checks = 0;
    verbose = $test$plusargs("VERBOSE");
  endfunction

  // DUT was reset : clear the model
  function void reset();
    ctrl   = '0;
    clkdiv = 32'(CLKDIV_RESET);
    int_en = '0;
    exp_tx.delete();
    exp_rx.delete();
    frame_active     = 0;
    last_frame_words = 0;
  endfunction

  function void err(string msg);
    errors++;
    $display("[%0t] ERROR (scoreboard): %s", $time, msg);
  endfunction

  function void check(bit cond, string msg);
    checks++;
    if (!cond) err(msg);
  endfunction

  // configuration the DUT will latch at the start of a frame
  function spi_cfg_t frame_cfg();
    return decode_cfg(ctrl, clkdiv);
  endfunction

  //--------------------------------------------------------------------------
  // SPI monitor callbacks
  //--------------------------------------------------------------------------
  function void frame_start(spi_cfg_t c, int cs_idx);
    frame_active = 1;
    cur_cfg      = c;
    check(cs_idx == c.cs,
          $sformatf("frame used CS%0d but CTRL.CS = %0d", cs_idx, c.cs));
  endfunction

  function void frame_end(int words);
    frame_active     = 0;
    last_frame_words = words;
    frames++;
  endfunction

  function void frame_abort();   // reset during a frame
    frame_active = 0;
  endfunction

  function void spi_observed(spi_txn t);
    bit [31:0] m   = width_mask(6'(t.cfg.nbits));
    bit [31:0] exp;
    bit [31:0] rxw;
    spi_words++;
    if (verbose) $display("[%0t] SB  : %s", $time, t.sprint());

    // 1. MOSI data
    if (exp_tx.size() == 0) begin
      err($sformatf("unexpected SPI word (TX model empty): %s", t.sprint()));
    end else begin
      exp = exp_tx.pop_front();
      check((exp & m) == t.mosi,
            $sformatf("MOSI mismatch: expected 0x%08h got 0x%08h [%s]",
                      exp & m, t.mosi, cfg2str(t.cfg)));
    end

    // 2. received word goes to the RX FIFO model (or is dropped)
    rxw = t.cfg.loopback ? t.mosi : t.miso;
    if (exp_rx.size() < FIFO_DEPTH) exp_rx.push_back(rxw & m);
    else                            rx_dropped++;
  endfunction

  //--------------------------------------------------------------------------
  // APB monitor callback
  //--------------------------------------------------------------------------
  function void apb_observed(apb_txn t);
    bit bad_addr = (t.addr[1:0] != 2'b00) || (t.addr > ADDR_LAST);
    apb_count++;
    if (verbose) $display("[%0t] SB  : APB %s", $time, t.sprint());

    // 4. address errors
    if (bad_addr) begin
      check(t.slverr == 1, $sformatf("no PSLVERR for bad address: %s", t.sprint()));
      if (!t.write)
        check(t.rdata == 0, $sformatf("bad-address read returned data: %s", t.sprint()));
      return;
    end

    if (t.write) begin
      case (t.addr)
        ADDR_CTRL: begin
          check(t.slverr == 0, $sformatf("unexpected PSLVERR: %s", t.sprint()));
          ctrl = t.data & CTRL_RW_MASK;
          if (t.data[CTRL_TXFLUSH]) exp_tx.delete();
          if (t.data[CTRL_RXFLUSH]) exp_rx.delete();
        end
        ADDR_CLKDIV: begin
          check(t.slverr == 0, $sformatf("unexpected PSLVERR: %s", t.sprint()));
          clkdiv = t.data & CLKDIV_MASK;
        end
        ADDR_TXDATA: begin
          // FIFO level is only certain when the engine cannot pop
          if (!ctrl[CTRL_EN] && !frame_active)
            check(t.slverr == (exp_tx.size() >= FIFO_DEPTH),
                  $sformatf("TXDATA PSLVERR=%0b but model level=%0d: %s",
                            t.slverr, exp_tx.size(), t.sprint()));
          if (!t.slverr) exp_tx.push_back(t.data);
          else           tx_rejected++;
        end
        ADDR_INT_EN: begin
          check(t.slverr == 0, $sformatf("unexpected PSLVERR: %s", t.sprint()));
          int_en = t.data & INT_MASK;
        end
        default: begin   // STATUS, RXDATA (read-only, ignored), INT_STAT (W1C)
          check(t.slverr == 0, $sformatf("unexpected PSLVERR: %s", t.sprint()));
        end
      endcase
    end else begin
      case (t.addr)
        ADDR_CTRL:
          check(t.rdata == ctrl && !t.slverr,
                $sformatf("CTRL read 0x%08h expected 0x%08h", t.rdata, ctrl));
        ADDR_CLKDIV:
          check(t.rdata == clkdiv && !t.slverr,
                $sformatf("CLKDIV read 0x%08h expected 0x%08h", t.rdata, clkdiv));
        ADDR_INT_EN:
          check(t.rdata == int_en && !t.slverr,
                $sformatf("INT_EN read 0x%08h expected 0x%08h", t.rdata, int_en));
        ADDR_TXDATA:
          check(t.rdata == 0 && !t.slverr,
                $sformatf("TXDATA (write-only) read returned 0x%08h", t.rdata));
        ADDR_RXDATA: begin
          if (exp_rx.size() == 0) begin
            check(t.slverr == 1 && t.rdata == 0,
                  $sformatf("RXDATA read with empty RX FIFO: %s", t.sprint()));
          end else begin
            bit [31:0] exp = exp_rx.pop_front();
            check(t.slverr == 0 && t.rdata == exp,
                  $sformatf("RXDATA mismatch: expected 0x%08h got %s", exp, t.sprint()));
          end
          check(t.wait_cycles == 1,
                $sformatf("RXDATA read should take 1 wait state, took %0d", t.wait_cycles));
        end
        ADDR_STATUS: begin
          check(!t.slverr, "unexpected PSLVERR on STATUS read");
          if (!frame_active) begin
            check(t.rdata[STAT_RX_LVL +: 4] == exp_rx.size(),
                  $sformatf("STATUS.RX_LEVEL=%0d model=%0d",
                            t.rdata[STAT_RX_LVL +: 4], exp_rx.size()));
            check(t.rdata[STAT_RX_EMPTY] == (exp_rx.size() == 0), "STATUS.RX_EMPTY wrong");
            check(t.rdata[STAT_RX_FULL]  == (exp_rx.size() == FIFO_DEPTH), "STATUS.RX_FULL wrong");
          end
          if (!frame_active && !ctrl[CTRL_EN] && !t.rdata[STAT_BUSY]) begin
            check(t.rdata[STAT_TX_LVL +: 4] == exp_tx.size(),
                  $sformatf("STATUS.TX_LEVEL=%0d model=%0d",
                            t.rdata[STAT_TX_LVL +: 4], exp_tx.size()));
            check(t.rdata[STAT_TX_EMPTY] == (exp_tx.size() == 0), "STATUS.TX_EMPTY wrong");
            check(t.rdata[STAT_TX_FULL]  == (exp_tx.size() == FIFO_DEPTH), "STATUS.TX_FULL wrong");
          end
          check(t.rdata[31:16] == 0 && t.rdata[7:5] == 0, "STATUS reserved bits not 0");
        end
        ADDR_INT_STAT:
          check(!t.slverr && t.rdata[31:5] == 0, "INT_STAT reserved bits not 0");
        default: ;
      endcase
    end
  endfunction

  //--------------------------------------------------------------------------
  // End-of-test checks
  //--------------------------------------------------------------------------
  function void final_check();
    if (ctrl[CTRL_EN] && exp_tx.size() != 0)
      err($sformatf("%0d TX word(s) were never transmitted", exp_tx.size()));
  endfunction

  function void report();
    $display("------------------------------------------------------------");
    $display(" Scoreboard summary");
    $display("   APB transactions : %0d", apb_count);
    $display("   SPI words        : %0d in %0d frame(s)", spi_words, frames);
    $display("   RX words dropped : %0d (RX overflow)", rx_dropped);
    $display("   TX writes refused: %0d (TX overflow)", tx_rejected);
    $display("   checks / errors  : %0d / %0d", checks, errors);
    $display("------------------------------------------------------------");
  endfunction

endclass : scoreboard
