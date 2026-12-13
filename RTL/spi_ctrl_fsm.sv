//------------------------------------------------------------------------------
// spi_ctrl_fsm.sv
// Author : Sreya
// Control FSM for the SPI master.
//
//   IDLE  --(EN & TX not empty: pop word, latch config, CS low)--> SETUP
//   SETUP --(half period: CS-to-first-edge setup time)-----------> XFER
//   XFER  --(2*N SCLK edges done)--------------------------------> DONE
//   DONE  --(push RX word; EN & TX not empty: pop next word)-----> SETUP
//         --(otherwise)------------------------------------------> HOLD
//   HOLD  --(half period: last-edge-to-CS hold time, then CS high)> GAP
//   GAP   --(half period: minimum CS high time)------------------> IDLE
//
// The configuration (CPOL, CPHA, LSB, WLEN, CS, LOOP, DIV) is latched when a
// frame starts (CS goes low) and is kept for the whole burst, so register
// writes made while the engine is busy only affect the next frame.
//
// Edge numbering inside a word: e = 0 .. 2N-1, even = leading, odd = trailing
//   CPHA = 0 : sample on leading edges, shift on trailing edges
//              (bit 0 is already on MOSI when CS goes low)
//   CPHA = 1 : shift on leading edges (except the first one), sample on
//              trailing edges
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_ctrl_fsm
  import spi_pkg::*;
(
  input  logic             clk,
  input  logic             rst_n,

  // live configuration from the register file
  input  logic             en,
  input  logic             cpol,
  input  logic             cpha,
  input  logic             lsb,
  input  logic [1:0]       wlen,
  input  logic [CS_W-1:0]  cs_sel,
  input  logic             loopback,
  input  logic [DIV_W-1:0] div,

  // FIFO status
  input  logic             tx_empty,
  input  logic             rx_full,

  // clock generator
  input  logic             tick,
  output logic             run,
  output logic             toggle,
  output logic             force_idle,

  // shifter controls
  output logic             load,
  output logic             shift,
  output logic             sample,

  // FIFO controls
  output logic             tx_pop,
  output logic             rx_push,

  // latched configuration (used by datapath for the current frame)
  output logic             cpol_l,
  output logic             cpha_l,
  output logic             lsb_l,
  output logic [5:0]       nbits_l,
  output logic             loop_l,
  output logic [DIV_W-1:0] div_l,

  // pins / status / events
  output logic [NUM_CS-1:0] cs_n,
  output logic              busy,
  output logic              evt_done,
  output logic              evt_rxovf,
  output logic              evt_idle
);

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_SETUP = 3'd1,
    S_XFER  = 3'd2,
    S_DONE  = 3'd3,
    S_HOLD  = 3'd4,
    S_GAP   = 3'd5
  } state_e;

  state_e     state_q, state_d;
  logic [6:0] edge_q;           // 0 .. 2N-1
  logic       last_edge;
  logic       start_word;

  assign last_edge  = (edge_q == {nbits_l, 1'b0} - 7'd1);
  assign start_word = en && !tx_empty;

  //--------------------------------------------------------------------------
  // Next state and datapath controls
  //--------------------------------------------------------------------------
  always_comb begin
    state_d   = state_q;
    run       = 1'b0;
    toggle    = 1'b0;
    load      = 1'b0;
    shift     = 1'b0;
    sample    = 1'b0;
    tx_pop    = 1'b0;
    rx_push   = 1'b0;
    evt_done  = 1'b0;
    evt_rxovf = 1'b0;
    evt_idle  = 1'b0;

    unique case (state_q)
      S_IDLE: begin
        if (start_word) begin
          tx_pop  = 1'b1;
          load    = 1'b1;
          state_d = S_SETUP;
        end
      end

      S_SETUP: begin
        run = 1'b1;
        if (tick) state_d = S_XFER;
      end

      S_XFER: begin
        run = 1'b1;
        if (tick) begin
          toggle = 1'b1;
          if (!edge_q[0]) begin            // leading edge
            if (!cpha_l)            sample = 1'b1;
            else if (edge_q != '0)  shift  = 1'b1;
          end else begin                   // trailing edge
            if (!cpha_l)            shift  = 1'b1;
            else                    sample = 1'b1;
          end
          if (last_edge) state_d = S_DONE;
        end
      end

      S_DONE: begin
        rx_push   = 1'b1;
        evt_done  = 1'b1;
        evt_rxovf = rx_full;
        if (start_word) begin              // continue the burst, CS stays low
          tx_pop  = 1'b1;
          load    = 1'b1;
          state_d = S_SETUP;
        end else begin
          state_d = S_HOLD;
        end
      end

      S_HOLD: begin
        run = 1'b1;
        if (tick) state_d = S_GAP;
      end

      S_GAP: begin
        run = 1'b1;
        if (tick) begin
          evt_idle = 1'b1;
          state_d  = S_IDLE;
        end
      end

      default: state_d = S_IDLE;
    endcase
  end

  //--------------------------------------------------------------------------
  // State, edge counter, latched configuration and chip select
  //--------------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= S_IDLE;
      edge_q  <= '0;
      cpol_l  <= 1'b0;
      cpha_l  <= 1'b0;
      lsb_l   <= 1'b0;
      nbits_l <= 6'd8;
      loop_l  <= 1'b0;
      div_l   <= '0;
      cs_n    <= '1;
    end else begin
      state_q <= state_d;

      // edge counter
      if (load)                          edge_q <= '0;
      else if (state_q == S_XFER && tick) edge_q <= edge_q + 7'd1;

      // a new frame starts: latch configuration and drive CS low
      if (state_q == S_IDLE && start_word) begin
        cpol_l  <= cpol;
        cpha_l  <= cpha;
        lsb_l   <= lsb;
        nbits_l <= wlen_bits(wlen);
        loop_l  <= loopback;
        div_l   <= div;
        cs_n    <= ~(NUM_CS'(1) << cs_sel);
      end

      // end of the hold time: release CS
      if (state_q == S_HOLD && tick)
        cs_n <= '1;
    end
  end

  assign busy       = (state_q != S_IDLE);
  assign force_idle = (state_q == S_IDLE);

endmodule : spi_ctrl_fsm
