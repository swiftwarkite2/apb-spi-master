//------------------------------------------------------------------------------
// coverage.sv: functional coverage
// Author: Madhumitha
//   cg_spi   - every SPI word: mode x word length x bit order, divider, CS,
//              loopback, data patterns
//   cg_apb   - every APB access: register x direction, errors, wait states
//   cg_fifo  - FIFO occupancy when TXDATA is written / RXDATA is read
//   cg_int   - interrupt status / enable / irq values seen on INT_STAT reads
//   cg_frame - number of words in each CS frame (bursts)
//------------------------------------------------------------------------------

// data pattern classes
typedef enum int { PAT_ZERO, PAT_ONES, PAT_ALT, PAT_OTHER } pat_e;

// APB address classes
typedef enum int { A_CTRL, A_CLKDIV, A_STATUS, A_TXDATA, A_RXDATA, A_INT_EN,
                   A_INT_STAT, A_UNMAPPED, A_MISALIGNED } addr_kind_e;

class coverage;

  //--------------------------------------------------------------------------
  covergroup cg_spi with function sample(spi_cfg_t c, pat_e mosi_pat, pat_e miso_pat);
    option.per_instance = 1;
    cp_mode : coverpoint {c.cpol, c.cpha} {
      bins mode0 = {2'b00}; bins mode1 = {2'b01};
      bins mode2 = {2'b10}; bins mode3 = {2'b11};
    }
    cp_wlen : coverpoint c.wlen {
      bins w8 = {WLEN_8}; bins w16 = {WLEN_16}; bins w32 = {WLEN_32}; bins rsvd = {WLEN_RSVD};
    }
    cp_lsb  : coverpoint c.lsb  { bins msb_first = {0}; bins lsb_first = {1}; }
    cp_cs   : coverpoint c.cs   { bins cs[] = {[0:3]}; }
    cp_loop : coverpoint c.loopback { bins normal = {0}; bins loopback = {1}; }
    cp_div  : coverpoint c.div {
      bins div0  = {0};
      bins div1  = {1};
      bins div_2_7    = {[2:7]};
      bins div_8_255  = {[8:255]};
      bins div_256up = {[256:65535]};
    }
    cp_mosi : coverpoint mosi_pat;
    cp_miso : coverpoint miso_pat;
    x_mode_wlen_lsb : cross cp_mode, cp_wlen, cp_lsb;
    x_mode_div      : cross cp_mode, cp_div;
    x_mode_loop     : cross cp_mode, cp_loop;
  endgroup

  //--------------------------------------------------------------------------
  covergroup cg_apb with function sample(addr_kind_e kind, bit write, bit err, int waits);
    option.per_instance = 1;
    cp_kind : coverpoint kind;
    cp_dir  : coverpoint write { bins read = {0}; bins write = {1}; }
    cp_err  : coverpoint err   { bins okay = {0}; bins slverr = {1}; }
    cp_wait : coverpoint waits { bins zero = {0}; bins one = {1}; }
    x_kind_dir : cross cp_kind, cp_dir;
    // error responses that the design can produce
    x_err : cross cp_kind, cp_dir, cp_err {
	  option.cross_auto_bin_max = 0; // count only the 6 named error bins
      bins txovf      = binsof(cp_kind) intersect {A_TXDATA}     && binsof(cp_dir.write) && binsof(cp_err.slverr);
      bins rxunf      = binsof(cp_kind) intersect {A_RXDATA}     && binsof(cp_dir.read)  && binsof(cp_err.slverr);
      bins unmap_rd   = binsof(cp_kind) intersect {A_UNMAPPED}   && binsof(cp_dir.read)  && binsof(cp_err.slverr);
      bins unmap_wr   = binsof(cp_kind) intersect {A_UNMAPPED}   && binsof(cp_dir.write) && binsof(cp_err.slverr);
      bins misal_rd   = binsof(cp_kind) intersect {A_MISALIGNED} && binsof(cp_dir.read)  && binsof(cp_err.slverr);
      bins misal_wr   = binsof(cp_kind) intersect {A_MISALIGNED} && binsof(cp_dir.write) && binsof(cp_err.slverr);
      ignore_bins rest = binsof(cp_err.okay);
    }
  endgroup

  //--------------------------------------------------------------------------
  covergroup cg_fifo with function sample(int tx_lvl, int rx_lvl, bit is_tx);
    option.per_instance = 1;
    cp_tx : coverpoint tx_lvl iff (is_tx) {
      bins empty = {0}; bins low = {[1:3]}; bins high = {[4:7]}; bins full = {8};
    }
    cp_rx : coverpoint rx_lvl iff (!is_tx) {
      bins empty = {0}; bins low = {[1:3]}; bins high = {[4:7]}; bins full = {8};
    }
  endgroup

  //--------------------------------------------------------------------------
  covergroup cg_int with function sample(bit [4:0] stat, bit [4:0] en, bit irq);
    option.per_instance = 1;
    cp_done  : coverpoint stat[INT_DONE];
    cp_txovf : coverpoint stat[INT_TXOVF];
    cp_rxovf : coverpoint stat[INT_RXOVF];
    cp_rxunf : coverpoint stat[INT_RXUNF];
    cp_idle  : coverpoint stat[INT_IDLE];
    cp_irq   : coverpoint irq;
    cp_masked: coverpoint ((stat != 0) && (en == 0)) { bins pending_masked = {1}; }
  endgroup

  //--------------------------------------------------------------------------
  covergroup cg_frame with function sample(int nwords);
    option.per_instance = 1;
    cp_words : coverpoint nwords {
      bins single = {1}; bins burst = {[2:7]}; bins fifo_full = {8}; bins long_burst = {[9:$]};
    }
  endgroup

  function new();
    cg_spi   = new();
    cg_apb   = new();
    cg_fifo  = new();
    cg_int   = new();
    cg_frame = new();
  endfunction

  static function pat_e classify(bit [31:0] d, int nbits);
    bit [31:0] m = width_mask(6'(nbits));
    d &= m;
    if (d == 0)                              return PAT_ZERO;
    if (d == m)                              return PAT_ONES;
    if (d == (32'hAAAA_AAAA & m) ||
        d == (32'h5555_5555 & m))            return PAT_ALT;
    return PAT_OTHER;
  endfunction

  static function addr_kind_e kind_of(bit [7:0] a);
    if (a[1:0] != 2'b00) return A_MISALIGNED;
    case (a)
      ADDR_CTRL:     return A_CTRL;
      ADDR_CLKDIV:   return A_CLKDIV;
      ADDR_STATUS:   return A_STATUS;
      ADDR_TXDATA:   return A_TXDATA;
      ADDR_RXDATA:   return A_RXDATA;
      ADDR_INT_EN:   return A_INT_EN;
      ADDR_INT_STAT: return A_INT_STAT;
      default:       return A_UNMAPPED;
    endcase
  endfunction

  function void sample_spi(spi_txn t);
    cg_spi.sample(t.cfg, classify(t.mosi, t.cfg.nbits), classify(t.miso, t.cfg.nbits));
  endfunction

  function void sample_apb(apb_txn t);
    cg_apb.sample(kind_of(t.addr), t.write, t.slverr, int'(t.wait_cycles));
  endfunction

  function void report();
    $display("------------------------------------------------------------");
    $display(" Functional coverage");
    $display("   cg_spi   : %6.2f %%", cg_spi.get_inst_coverage());
    $display("   cg_apb   : %6.2f %%", cg_apb.get_inst_coverage());
    $display("   cg_fifo  : %6.2f %%", cg_fifo.get_inst_coverage());
    $display("   cg_int   : %6.2f %%", cg_int.get_inst_coverage());
    $display("   cg_frame : %6.2f %%", cg_frame.get_inst_coverage());
    $display("------------------------------------------------------------");
  endfunction

endclass : coverage
