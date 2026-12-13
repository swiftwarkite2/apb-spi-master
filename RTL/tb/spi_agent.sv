//------------------------------------------------------------------------------
// spi_agent.sv : SPI slave model (active) and SPI monitor (passive)
// Author : Preethi
//------------------------------------------------------------------------------

//------------------------------------------------------------------------------
// SPI slave model
//  - Responds to the configuration the DUT latched when CS went low.
//  - Drives MISO on its shift edges with a small clock-to-out delay:
//      CPHA = 0 : first bit when CS falls, then on every trailing edge
//      CPHA = 1 : on every leading edge
//  - Response words come from resp_q (tests can preload it) or are random.
//------------------------------------------------------------------------------
class spi_slave;
  virtual spi_if.SLAVE vif;
  scoreboard           sb;
  bit [31:0]           resp_q[$];   // words to return on MISO
  bit [31:0]           sent_q[$];   // words actually started on MISO
  realtime             tco = 2ns;   // clock-to-out delay

  function new(virtual spi_if.SLAVE vif, scoreboard sb);
    this.vif = vif; this.sb = sb;
  endfunction

  function bit [31:0] next_word();
    bit [31:0] w = resp_q.size() ? resp_q.pop_front() : $urandom();
    sent_q.push_back(w);
    return w;
  endfunction

  task drive_bit(bit [31:0] w, int idx, spi_cfg_t c);
    bit b = c.lsb ? w[idx] : w[c.nbits - 1 - idx];
    vif.miso <= #(tco) b;
  endtask

  task run();
    vif.miso = 1'b0;
    forever begin
      @(vif.cs_n);
      if (vif.presetn === 1'b1 && vif.cs_n !== '1) do_frame(sb.frame_cfg());
    end
  endtask

  task do_frame(spi_cfg_t c);
    int        idx  = 0;
    bit [31:0] word = next_word();
    logic      prev = vif.sclk;
    if (!c.cpha) drive_bit(word, 0, c);
    forever begin
      @(vif.sclk or vif.cs_n or vif.presetn);
      if (vif.presetn !== 1'b1 || vif.cs_n === '1) break;
      if (vif.sclk !== prev) begin
        bit leading = (vif.sclk !== c.cpol);
        prev = vif.sclk;
        if (!c.cpha) begin
          if (!leading) begin               // trailing: present next bit
            idx++;
            if (idx == c.nbits) begin idx = 0; word = next_word(); end
            drive_bit(word, idx, c);
          end
        end else begin
          if (leading) drive_bit(word, idx, c);
          else begin                        // trailing: master sampled
            idx++;
            if (idx == c.nbits) begin idx = 0; word = next_word(); end
          end
        end
      end
    end
    vif.miso <= #(tco) 1'b0;
  endtask
endclass : spi_slave

//------------------------------------------------------------------------------
// SPI monitor
//  - Decodes MOSI and MISO words at the protocol sampling edge.
//  - Protocol / timing checks:
//      * SCLK is at CPOL when CS falls and when CS rises
//      * only one chip select active, and it does not change in a frame
//      * no partial words when CS rises
//      * SCLK half period inside a word = (DIV + 1) PCLK cycles
//      * CS-fall to first edge, last edge to CS-rise and CS-high time are
//        each at least one half period
//------------------------------------------------------------------------------
class spi_monitor;
  virtual spi_if.MON vif;
  scoreboard         sb;
  coverage           cov;
  int                errors;
  realtime           last_cs_rise = -1;
  int                last_div     = 0;

  function new(virtual spi_if.MON vif, scoreboard sb, coverage cov);
    this.vif = vif; this.sb = sb; this.cov = cov;
  endfunction

  function void err(string msg);
    errors++;
    sb.errors++;
    $display("[%0t] ERROR (spi_monitor): %s", $time, msg);
  endfunction

  function int cs_index(logic [NUM_CS-1:0] cs_n);
    for (int i = 0; i < NUM_CS; i++) if (cs_n[i] === 1'b0) return i;
    return -1;
  endfunction

  task run();
    forever begin
      @(vif.cs_n);
      if (vif.presetn === 1'b1 && vif.cs_n !== '1) collect_frame();
    end
  endtask

  task collect_frame();
    spi_cfg_t  c      = sb.frame_cfg();
    int        cs     = cs_index(vif.cs_n);
    logic [NUM_CS-1:0] cs_val = vif.cs_n;
    realtime   half   = (c.div + 1) * PCLK_PERIOD;
    realtime   t_cs   = $realtime;
    realtime   t_prev = -1;
    int        bits   = 0;
    int        words  = 0;
    bit [31:0] mo     = '0;
    bit [31:0] mi     = '0;
    logic      prev   = vif.sclk;

    if ($countones(~vif.cs_n) != 1)
      err($sformatf("more than one chip select active: cs_n=%b", vif.cs_n));
    if (vif.sclk !== c.cpol)
      err($sformatf("SCLK=%b at CS fall, expected CPOL=%0b", vif.sclk, c.cpol));
    if (last_cs_rise >= 0 && (t_cs - last_cs_rise) < (last_div + 1) * PCLK_PERIOD)
      err($sformatf("CS high time %0t shorter than a half period", t_cs - last_cs_rise));
    sb.frame_start(c, cs);

    forever begin
      @(vif.sclk or vif.cs_n or vif.presetn);

      if (vif.presetn !== 1'b1) begin       // reset in the middle of a frame
        sb.frame_abort();
        return;
      end

      if (vif.cs_n === '1) begin            // end of frame
        if (bits != 0)
          err($sformatf("CS released after a partial word (%0d of %0d bits)", bits, c.nbits));
        if (vif.sclk !== c.cpol)
          err($sformatf("SCLK=%b at CS rise, expected CPOL=%0b", vif.sclk, c.cpol));
        if (t_prev >= 0 && ($realtime - t_prev) < half)
          err("CS released less than a half period after the last SCLK edge");
        last_cs_rise = $realtime;
        last_div     = c.div;
        sb.frame_end(words);
        cov.cg_frame.sample(words);
        return;
      end

      if (vif.cs_n !== cs_val)
        err($sformatf("chip select changed inside a frame: %b -> %b", cs_val, vif.cs_n));

      if (vif.sclk !== prev) begin
        bit leading = (vif.sclk !== c.cpol);
        prev = vif.sclk;

        // timing: first edge of a word vs. later edges
        if (bits == 0 && leading) begin
          if (words == 0 && ($realtime - t_cs) < half)
            err("first SCLK edge less than a half period after CS fall");
        end else if (t_prev >= 0 && ($realtime - t_prev) != half) begin
          err($sformatf("SCLK half period %0t, expected %0t (DIV=%0d)",
                        $realtime - t_prev, half, c.div));
        end
        t_prev = $realtime;

        // sample edge: leading for CPHA=0, trailing for CPHA=1
        if (leading == !c.cpha) begin
          if (c.lsb) begin
            mo[bits] = vif.mosi;
            mi[bits] = vif.miso;
          end else begin
            mo = {mo[30:0], vif.mosi};
            mi = {mi[30:0], vif.miso};
          end
          bits++;
          if (bits == c.nbits) begin
            spi_txn t = new();
            t.mosi = mo; t.miso = mi; t.cfg = c; t.cs_idx = cs; t.word_idx = words;
            sb.spi_observed(t);
            cov.sample_spi(t);
            words++;
            bits = 0; mo = '0; mi = '0;
          end
        end
      end
    end
  endtask
endclass : spi_monitor
