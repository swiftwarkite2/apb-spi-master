//------------------------------------------------------------------------------
// tb_types.sv: common types and transaction classes
// Author : Sreya
//------------------------------------------------------------------------------

// PCLK period used by timing checks (must match tb_top)
localparam realtime PCLK_PERIOD = 10ns;

// Configuration of one SPI frame (decoded from CTRL / CLKDIV)
typedef struct {
  bit        en;
  bit        cpol;
  bit        cpha;
  bit        lsb;
  bit [1:0]  wlen;
  int        nbits;
  int        cs;
  bit        loopback;
  int        div;
} spi_cfg_t;

function automatic spi_cfg_t decode_cfg(bit [31:0] ctrl, bit [31:0] clkdiv);
  spi_cfg_t c;
  c.en       = ctrl[CTRL_EN];
  c.cpol     = ctrl[CTRL_CPOL];
  c.cpha     = ctrl[CTRL_CPHA];
  c.lsb      = ctrl[CTRL_LSB];
  c.wlen     = ctrl[CTRL_WLEN +: 2];
  // independent of spi_pkg::wlen_bits() so a bug there is not hidden
  case (c.wlen)
    2'b01:   c.nbits = 16;
    2'b10:   c.nbits = 32;
    default: c.nbits = 8;     // 2'b00 and the reserved code 2'b11
  endcase
  c.cs       = int'(ctrl[CTRL_CS +: 2]);
  c.loopback = ctrl[CTRL_LOOP];
  c.div      = int'(clkdiv[15:0]);
  return c;
endfunction

function automatic string cfg2str(spi_cfg_t c);
  return $sformatf("mode%0d(cpol=%0b cpha=%0b) %0d-bit %s cs=%0d loop=%0b div=%0d",
                   {c.cpol, c.cpha}, c.cpol, c.cpha, c.nbits,
                   c.lsb ? "LSB-first" : "MSB-first", c.cs, c.loopback, c.div);
endfunction

function automatic string addr2str(bit [7:0] a);
  case (a)
    ADDR_CTRL:     return "CTRL";
    ADDR_CLKDIV:   return "CLKDIV";
    ADDR_STATUS:   return "STATUS";
    ADDR_TXDATA:   return "TXDATA";
    ADDR_RXDATA:   return "RXDATA";
    ADDR_INT_EN:   return "INT_EN";
    ADDR_INT_STAT: return "INT_STAT";
    default:       return $sformatf("0x%02h", a);
  endcase
endfunction

//------------------------------------------------------------------------------
// APB transaction
//------------------------------------------------------------------------------
class apb_txn;
  rand bit        write;
  rand bit [7:0]  addr;
  rand bit [31:0] data;
  bit      [31:0] rdata;
  bit             slverr;
  int unsigned    wait_cycles;

  // by default only legal, aligned register addresses
  constraint c_addr { addr inside {ADDR_CTRL, ADDR_CLKDIV, ADDR_STATUS, ADDR_TXDATA,
                                   ADDR_RXDATA, ADDR_INT_EN, ADDR_INT_STAT}; }

  function string sprint();
    return $sformatf("%s %-8s %s=0x%08h err=%0b wait=%0d",
                     write ? "WR" : "RD", addr2str(addr),
                     write ? "wdata" : "rdata", write ? data : rdata,
                     slverr, wait_cycles);
  endfunction
endclass : apb_txn

//------------------------------------------------------------------------------
// SPI word observed on the pins
//------------------------------------------------------------------------------
class spi_txn;
  bit [31:0] mosi;       // word shifted out by the master
  bit [31:0] miso;       // word shifted in from the slave pin
  spi_cfg_t  cfg;        // frame configuration
  int        cs_idx;     // chip select that was low
  int        word_idx;   // position of the word inside the frame

  function string sprint();
    return $sformatf("SPI word %0d cs%0d mosi=0x%08h miso=0x%08h [%s]",
                     word_idx, cs_idx, mosi, miso, cfg2str(cfg));
  endfunction
endclass : spi_txn

//------------------------------------------------------------------------------
// Random SPI configuration used by the random test
//------------------------------------------------------------------------------
class spi_rand_cfg;
  rand bit       cpol, cpha, lsb, loopback;
  rand bit [1:0] wlen;
  rand bit [1:0] cs;
  rand bit [15:0] div;
  rand int        nwords;

  constraint c_div    { div dist { 0 := 3, 1 := 3, [2:7] := 3, [8:40] := 1 }; }
  constraint c_wlen   { wlen dist { WLEN_8 := 4, WLEN_16 := 3, WLEN_32 := 3, WLEN_RSVD := 1 }; }
  constraint c_loop   { loopback dist { 0 := 4, 1 := 1 }; }
  constraint c_nwords { nwords dist { 1 := 2, [2:7] := 4, 8 := 2, [9:12] := 1 }; }

  function bit [31:0] ctrl_word();
    bit [31:0] c = '0;
    c[CTRL_EN]        = 1'b1;
    c[CTRL_CPOL]      = cpol;
    c[CTRL_CPHA]      = cpha;
    c[CTRL_LSB]       = lsb;
    c[CTRL_WLEN +: 2] = wlen;
    c[CTRL_CS   +: 2] = cs;
    c[CTRL_LOOP]      = loopback;
    return c;
  endfunction
endclass : spi_rand_cfg
