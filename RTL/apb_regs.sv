//------------------------------------------------------------------------------
// apb_regs.sv
// Author : Preethi
// APB slave interface + register file + interrupt logic.
//
// APB behaviour
//  - Writes and reads take effect when PSEL & PENABLE & PREADY.
//  - Reads of RXDATA insert ONE wait state (PREADY low for one cycle);
//    every other access completes with zero wait states.
//  - PSLVERR is asserted (only in the completing cycle) for:
//      * an unmapped address (> 0x18)
//      * a misaligned address (PADDR[1:0] != 0)
//      * a write to TXDATA while the TX FIFO is full   (data dropped)
//      * a read  of RXDATA while the RX FIFO is empty  (returns 0)
//    An access that gets PSLVERR has no other side effect except
//    setting the matching TXOVF / RXUNF interrupt status bit.
//  - Writes to read-only registers (STATUS, RXDATA) are ignored (no error).
//  - Reads of the write-only TXDATA register return 0.
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module apb_regs
  import spi_pkg::*;
(
  input  logic                pclk,
  input  logic                presetn,

  // APB slave port
  input  logic                psel,
  input  logic                penable,
  input  logic                pwrite,
  input  logic [APB_AW-1:0]   paddr,
  input  logic [APB_DW-1:0]   pwdata,
  output logic [APB_DW-1:0]   prdata,
  output logic                pready,
  output logic                pslverr,

  // Configuration outputs to the SPI engine
  output logic                cfg_en,
  output logic                cfg_cpol,
  output logic                cfg_cpha,
  output logic                cfg_lsb,
  output logic [1:0]          cfg_wlen,
  output logic [CS_W-1:0]     cfg_cs,
  output logic                cfg_loop,
  output logic [DIV_W-1:0]    cfg_div,

  // TX FIFO write side
  output logic                tx_push,
  output logic [31:0]         tx_wdata,
  output logic                tx_flush,
  input  logic                tx_full,
  input  logic                tx_empty,
  input  logic [LVL_W-1:0]    tx_level,

  // RX FIFO read side
  output logic                rx_pop,
  output logic                rx_flush,
  input  logic [31:0]         rx_rdata,
  input  logic                rx_full,
  input  logic                rx_empty,
  input  logic [LVL_W-1:0]    rx_level,

  // Engine status / events
  input  logic                busy,
  input  logic                evt_done,
  input  logic                evt_rxovf,
  input  logic                evt_idle,

  output logic                irq
);

  //--------------------------------------------------------------------------
  // Registers
  //--------------------------------------------------------------------------
  logic [8:0]         ctrl_q;
  logic [DIV_W-1:0]   clkdiv_q;
  logic [NUM_INT-1:0] int_en_q;
  logic [NUM_INT-1:0] int_stat_q;
  logic               rd_wait_q;      // RXDATA wait state already inserted

  //--------------------------------------------------------------------------
  // APB decode
  //--------------------------------------------------------------------------
  logic access, addr_ok, is_rx_rd, xfer, wr, rd, err;

  assign access   = psel && penable;
  assign addr_ok  = (paddr[1:0] == 2'b00) && (paddr <= ADDR_LAST);
  assign is_rx_rd = access && !pwrite && (paddr == ADDR_RXDATA);

  // PREADY: low for exactly one cycle on an RXDATA read
  assign pready   = access && !(is_rx_rd && !rd_wait_q);

  assign xfer = access && pready;           // transfer completes this cycle
  assign wr   = xfer &&  pwrite;
  assign rd   = xfer && !pwrite;

  assign err  = !addr_ok
             || ( pwrite && (paddr == ADDR_TXDATA) && tx_full)
             || (!pwrite && (paddr == ADDR_RXDATA) && rx_empty);

  assign pslverr = xfer && err;

  always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) rd_wait_q <= 1'b0;
    else          rd_wait_q <= is_rx_rd && !rd_wait_q;
  end

  //--------------------------------------------------------------------------
  // Write side effects
  //--------------------------------------------------------------------------
  logic wr_ok;
  assign wr_ok = wr && !err;

  assign tx_push  = wr_ok && (paddr == ADDR_TXDATA);
  assign tx_wdata = pwdata;
  assign tx_flush = wr_ok && (paddr == ADDR_CTRL) && pwdata[CTRL_TXFLUSH];
  assign rx_flush = wr_ok && (paddr == ADDR_CTRL) && pwdata[CTRL_RXFLUSH];
  assign rx_pop   = rd && !err && (paddr == ADDR_RXDATA);

  // Interrupt events (status bits are SET by events, CLEARED by W1C)
  logic [NUM_INT-1:0] int_set, int_clr;
  always_comb begin
    int_set            = '0;
    int_set[INT_DONE]  = evt_done;
    int_set[INT_TXOVF] = wr && (paddr == ADDR_TXDATA) && tx_full && addr_ok;
    int_set[INT_RXOVF] = evt_rxovf;
    int_set[INT_RXUNF] = rd && (paddr == ADDR_RXDATA) && rx_empty && addr_ok;
    int_set[INT_IDLE]  = evt_idle;
    int_clr = (wr_ok && (paddr == ADDR_INT_STAT)) ? pwdata[NUM_INT-1:0] : '0;
  end

  always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      ctrl_q     <= '0;
      clkdiv_q   <= CLKDIV_RESET;
      int_en_q   <= '0;
      int_stat_q <= '0;
    end else begin
      if (wr_ok && (paddr == ADDR_CTRL))   ctrl_q   <= pwdata[8:0];
      if (wr_ok && (paddr == ADDR_CLKDIV)) clkdiv_q <= pwdata[DIV_W-1:0];
      if (wr_ok && (paddr == ADDR_INT_EN)) int_en_q <= pwdata[NUM_INT-1:0];
      // a new event wins over a clear in the same cycle
      int_stat_q <= (int_stat_q & ~int_clr) | int_set;
    end
  end

  //--------------------------------------------------------------------------
  // Read mux (PRDATA is 0 outside a read access)
  //--------------------------------------------------------------------------
  logic [31:0] status_w;
  always_comb begin
    status_w                = '0;
    status_w[STAT_BUSY]     = busy;
    status_w[STAT_TX_EMPTY] = tx_empty;
    status_w[STAT_TX_FULL]  = tx_full;
    status_w[STAT_RX_EMPTY] = rx_empty;
    status_w[STAT_RX_FULL]  = rx_full;
    status_w[STAT_TX_LVL +: 4] = 4'(tx_level);
    status_w[STAT_RX_LVL +: 4] = 4'(rx_level);
  end

  always_comb begin
    prdata = '0;
    if (access && !pwrite && addr_ok) begin
      case (paddr)
        ADDR_CTRL:     prdata = {23'b0, ctrl_q};
        ADDR_CLKDIV:   prdata = {16'b0, clkdiv_q};
        ADDR_STATUS:   prdata = status_w;
        ADDR_TXDATA:   prdata = '0;
        ADDR_RXDATA:   prdata = rx_empty ? '0 : rx_rdata;
        ADDR_INT_EN:   prdata = {27'b0, int_en_q};
        ADDR_INT_STAT: prdata = {27'b0, int_stat_q};
        default:       prdata = '0;
      endcase
    end
  end

  //--------------------------------------------------------------------------
  // Outputs
  //--------------------------------------------------------------------------
  assign cfg_en   = ctrl_q[CTRL_EN];
  assign cfg_cpol = ctrl_q[CTRL_CPOL];
  assign cfg_cpha = ctrl_q[CTRL_CPHA];
  assign cfg_lsb  = ctrl_q[CTRL_LSB];
  assign cfg_wlen = ctrl_q[CTRL_WLEN +: 2];
  assign cfg_cs   = ctrl_q[CTRL_CS +: CS_W];
  assign cfg_loop = ctrl_q[CTRL_LOOP];
  assign cfg_div  = clkdiv_q;

  assign irq = |(int_stat_q & int_en_q);

endmodule : apb_regs
