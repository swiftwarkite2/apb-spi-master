//------------------------------------------------------------------------------
// apb_spi_master.sv
// Author : Ethan
// ECE-571 Fall 2026 Final Project : APB-Controlled SPI Master (top level)
//
//   APB  --> apb_regs --> TX FIFO --> spi_shifter --> MOSI
//                    <-- RX FIFO <-- spi_shifter <-- MISO
//            spi_ctrl_fsm + spi_clk_gen generate SCLK, CS_n and all timing
//
// Features
//   * AMBA APB slave with PREADY wait state (RXDATA) and PSLVERR
//   * SPI modes 0-3 (CPOL / CPHA), MSB or LSB first
//   * 8 / 16 / 32-bit words, 4 chip selects, internal loopback
//   * Programmable SCLK = PCLK / (2 * (DIV + 1))
//   * 8-entry TX and RX FIFOs with flush, overflow / underflow detection
//   * Maskable interrupt: DONE, TXOVF, RXOVF, RXUNF, IDLE
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module apb_spi_master
  import spi_pkg::*;
(
  // APB
  input  logic                pclk,
  input  logic                presetn,
  input  logic                psel,
  input  logic                penable,
  input  logic                pwrite,
  input  logic [APB_AW-1:0]   paddr,
  input  logic [APB_DW-1:0]   pwdata,
  output logic [APB_DW-1:0]   prdata,
  output logic                pready,
  output logic                pslverr,

  // SPI
  output logic                sclk,
  output logic                mosi,
  input  logic                miso,
  output logic [NUM_CS-1:0]   cs_n,

  // Interrupt
  output logic                irq
);

  //--------------------------------------------------------------------------
  // Internal signals
  //--------------------------------------------------------------------------
  logic             cfg_en, cfg_cpol, cfg_cpha, cfg_lsb, cfg_loop;
  logic [1:0]       cfg_wlen;
  logic [CS_W-1:0]  cfg_cs;
  logic [DIV_W-1:0] cfg_div;

  logic             tx_push, tx_pop, tx_flush, tx_full, tx_empty;
  logic [31:0]      tx_wdata, tx_rdata;
  logic [LVL_W-1:0] tx_level;

  logic             rx_push, rx_pop, rx_flush, rx_full, rx_empty;
  logic [31:0]      rx_wdata, rx_rdata;
  logic [LVL_W-1:0] rx_level;

  logic             busy, evt_done, evt_rxovf, evt_idle;
  logic             run, tick, toggle, force_idle;
  logic             load, shift, sample;
  logic             cpol_l, cpha_l, lsb_l, loop_l;
  logic [5:0]       nbits_l;
  logic [DIV_W-1:0] div_l;
  logic             mosi_int, miso_int;

  //--------------------------------------------------------------------------
  // APB interface, register file and interrupts
  //--------------------------------------------------------------------------
  apb_regs u_regs (
    .pclk      (pclk),
    .presetn   (presetn),
    .psel      (psel),
    .penable   (penable),
    .pwrite    (pwrite),
    .paddr     (paddr),
    .pwdata    (pwdata),
    .prdata    (prdata),
    .pready    (pready),
    .pslverr   (pslverr),
    .cfg_en    (cfg_en),
    .cfg_cpol  (cfg_cpol),
    .cfg_cpha  (cfg_cpha),
    .cfg_lsb   (cfg_lsb),
    .cfg_wlen  (cfg_wlen),
    .cfg_cs    (cfg_cs),
    .cfg_loop  (cfg_loop),
    .cfg_div   (cfg_div),
    .tx_push   (tx_push),
    .tx_wdata  (tx_wdata),
    .tx_flush  (tx_flush),
    .tx_full   (tx_full),
    .tx_empty  (tx_empty),
    .tx_level  (tx_level),
    .rx_pop    (rx_pop),
    .rx_flush  (rx_flush),
    .rx_rdata  (rx_rdata),
    .rx_full   (rx_full),
    .rx_empty  (rx_empty),
    .rx_level  (rx_level),
    .busy      (busy),
    .evt_done  (evt_done),
    .evt_rxovf (evt_rxovf),
    .evt_idle  (evt_idle),
    .irq       (irq)
  );

  //--------------------------------------------------------------------------
  // FIFOs
  //--------------------------------------------------------------------------
  sync_fifo #(.WIDTH(32), .DEPTH(FIFO_DEPTH)) u_tx_fifo (
    .clk   (pclk),
    .rst_n (presetn),
    .flush (tx_flush),
    .push  (tx_push),
    .wdata (tx_wdata),
    .pop   (tx_pop),
    .rdata (tx_rdata),
    .full  (tx_full),
    .empty (tx_empty),
    .level (tx_level)
  );

  sync_fifo #(.WIDTH(32), .DEPTH(FIFO_DEPTH)) u_rx_fifo (
    .clk   (pclk),
    .rst_n (presetn),
    .flush (rx_flush),
    .push  (rx_push),
    .wdata (rx_wdata),
    .pop   (rx_pop),
    .rdata (rx_rdata),
    .full  (rx_full),
    .empty (rx_empty),
    .level (rx_level)
  );

  //--------------------------------------------------------------------------
  // Control FSM
  //--------------------------------------------------------------------------
  spi_ctrl_fsm u_fsm (
    .clk        (pclk),
    .rst_n      (presetn),
    .en         (cfg_en),
    .cpol       (cfg_cpol),
    .cpha       (cfg_cpha),
    .lsb        (cfg_lsb),
    .wlen       (cfg_wlen),
    .cs_sel     (cfg_cs),
    .loopback   (cfg_loop),
    .div        (cfg_div),
    .tx_empty   (tx_empty),
    .rx_full    (rx_full),
    .tick       (tick),
    .run        (run),
    .toggle     (toggle),
    .force_idle (force_idle),
    .load       (load),
    .shift      (shift),
    .sample     (sample),
    .tx_pop     (tx_pop),
    .rx_push    (rx_push),
    .cpol_l     (cpol_l),
    .cpha_l     (cpha_l),
    .lsb_l      (lsb_l),
    .nbits_l    (nbits_l),
    .loop_l     (loop_l),
    .div_l      (div_l),
    .cs_n       (cs_n),
    .busy       (busy),
    .evt_done   (evt_done),
    .evt_rxovf  (evt_rxovf),
    .evt_idle   (evt_idle)
  );

  //--------------------------------------------------------------------------
  // Clock generator
  //--------------------------------------------------------------------------
  spi_clk_gen u_clkgen (
    .clk        (pclk),
    .rst_n      (presetn),
    .run        (run),
    .div        (div_l),
    .toggle     (toggle),
    .force_idle (force_idle),
    .idle_level (cfg_cpol),
    .tick       (tick),
    .sclk       (sclk)
  );

  //--------------------------------------------------------------------------
  // Shift registers
  //--------------------------------------------------------------------------
  assign miso_int = loop_l ? mosi_int : miso;

  spi_shifter u_shifter (
    .clk       (pclk),
    .rst_n     (presetn),
    .load      (load),
    .load_data (tx_rdata),
    .shift     (shift),
    .sample    (sample),
    .lsb       (lsb_l),
    .nbits     (nbits_l),
    .miso_in   (miso_int),
    .mosi_out  (mosi_int),
    .rx_word   (rx_wdata)
  );

  // MOSI is driven low whenever no slave is selected
  assign mosi = (&cs_n) ? 1'b0 : mosi_int;

endmodule : apb_spi_master
