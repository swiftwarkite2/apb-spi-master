//------------------------------------------------------------------------------
// apb_spi_sva.sv
// Author : Madhumitha
// SystemVerilog Assertions for the APB-controlled SPI master.
// Bound to the DUT with "bind" (see bottom of file) so the RTL is unchanged.
//
// APB protocol (AMBA APB spec)
//   AP1  PENABLE is only asserted together with PSEL
//   AP2  a SETUP phase (PSEL & !PENABLE) is followed by an ACCESS phase
//   AP3  PENABLE is low in the first cycle of a transfer
//   AP4  while waiting (PREADY = 0) address, direction, data are stable
//   AP5  PSLVERR only in the completing cycle of a transfer
//   AP6  control signals are never X/Z out of reset
//   AP7  PRDATA is known when a read completes
// DUT specific APB behaviour
//   AD1  at most one wait state on any access
//   AD2  only RXDATA reads insert a wait state
//   AD3  PSLVERR on an unmapped or misaligned address
// SPI protocol
//   SP1  at most one chip select active
//   SP2  SCLK is at CPOL whenever the engine is idle
//   SP3  SCLK never toggles while no chip select is active
//   SP4  chip select is stable during a word
//   SP5  MOSI does not change on a sampling edge
//   SP6  SCLK is back at its idle level when CS is released
//   SP7  SCLK half period inside a word = DIV + 1 PCLK cycles
//   SP8  outputs never X/Z out of reset
// Interrupt
//   IN1  irq = |(INT_STAT & INT_EN)
//   IN2  an interrupt event always sets its status bit, even when software
//        clears the same bit (W1C) in the same cycle
//------------------------------------------------------------------------------
`timescale 1ns/1ps

// Assertion failure counter shared with tb_top (a package variable avoids a
// hierarchical reference into the bound instance, which some simulators'
// optimizers cannot resolve).
package sva_status_pkg;
  int unsigned sva_fail_count = 0;
endpackage : sva_status_pkg

module apb_spi_sva
  import spi_pkg::*;
(
  input logic                pclk,
  input logic                presetn,
  // APB
  input logic                psel,
  input logic                penable,
  input logic                pwrite,
  input logic [APB_AW-1:0]   paddr,
  input logic [APB_DW-1:0]   pwdata,
  input logic [APB_DW-1:0]   prdata,
  input logic                pready,
  input logic                pslverr,
  // SPI
  input logic                sclk,
  input logic                mosi,
  input logic [NUM_CS-1:0]   cs_n,
  input logic                irq,
  // internal
  input logic [2:0]          state,
  input logic                cfg_cpol,
  input logic                cpol_l,
  input logic [DIV_W-1:0]    div_l,
  input logic                sample,
  input logic                busy,
  input logic [NUM_INT-1:0]  int_stat,
  input logic [NUM_INT-1:0]  int_set,
  input logic [NUM_INT-1:0]  int_en
);

  localparam logic [2:0] S_IDLE = 3'd0;
  localparam logic [2:0] S_XFER = 3'd2;

  import sva_status_pkg::*;

  default clocking cb @(posedge pclk); endclocking
  default disable iff (!presetn);

  logic access;
  assign access = psel && penable;

  //--------------------------------------------------------------------------
  // APB protocol
  //--------------------------------------------------------------------------
  AP1_penable_needs_psel : assert property (penable |-> psel)
    else begin sva_fail_count++; $error("AP1: PENABLE without PSEL"); end

  AP2_setup_then_access : assert property ((psel && !penable) |=> (psel && penable))
    else begin sva_fail_count++; $error("AP2: SETUP phase not followed by ACCESS"); end

  AP3_first_cycle_setup : assert property ($rose(psel) |-> !penable)
    else begin sva_fail_count++; $error("AP3: PENABLE high in the first cycle of a transfer"); end

  AP4_stable_in_wait : assert property ((access && !pready) |=>
                                        (access && $stable(paddr) && $stable(pwrite) &&
                                         (!pwrite || $stable(pwdata))))
    else begin sva_fail_count++; $error("AP4: APB signals changed during a wait state"); end

  AP5_slverr_qualified : assert property (pslverr |-> (access && pready))
    else begin sva_fail_count++; $error("AP5: PSLVERR outside the completing cycle"); end

  AP6_no_x_ctrl : assert property (!$isunknown({psel, penable}))
    else begin sva_fail_count++; $error("AP6: X/Z on PSEL/PENABLE"); end

  AP6_no_x_addr : assert property (psel |-> !$isunknown({paddr, pwrite}))
    else begin sva_fail_count++; $error("AP6: X/Z on PADDR/PWRITE during a transfer"); end

  AP7_prdata_known : assert property ((access && pready && !pwrite) |-> !$isunknown(prdata))
    else begin sva_fail_count++; $error("AP7: PRDATA unknown on a completing read"); end

  //--------------------------------------------------------------------------
  // DUT-specific APB behaviour
  //--------------------------------------------------------------------------
  AD1_max_one_wait : assert property ((access && !pready) |=> pready)
    else begin sva_fail_count++; $error("AD1: more than one wait state"); end

  AD2_wait_only_rx : assert property ((access && !(!pwrite && paddr == ADDR_RXDATA)) |-> pready)
    else begin sva_fail_count++; $error("AD2: wait state on an access other than an RXDATA read"); end

  AD3_bad_addr_err : assert property ((access && pready &&
                                       ((paddr[1:0] != 2'b00) || (paddr > ADDR_LAST))) |-> pslverr)
    else begin sva_fail_count++; $error("AD3: no PSLVERR for an unmapped/misaligned address"); end

  //--------------------------------------------------------------------------
  // SPI protocol
  //--------------------------------------------------------------------------
  SP1_onehot_cs : assert property ($onehot0(~cs_n))
    else begin sva_fail_count++; $error("SP1: more than one chip select active (cs_n=%b)", cs_n); end

  SP2_sclk_idle : assert property ((state == S_IDLE && $past(state) == S_IDLE &&
                                    $past(presetn)) |-> (sclk == $past(cfg_cpol)))
    else begin sva_fail_count++; $error("SP2: SCLK not at CPOL while idle"); end

  SP3_no_sclk_without_cs : assert property (($changed(sclk) && $past(state) != S_IDLE) |-> (cs_n != '1))
    else begin sva_fail_count++; $error("SP3: SCLK toggled with no chip select active"); end

  SP4_cs_stable_in_word : assert property ((state == S_XFER && $past(state) == S_XFER) |-> $stable(cs_n))
    else begin sva_fail_count++; $error("SP4: chip select changed during a word"); end

  SP5_mosi_stable_at_sample : assert property (sample |=> $stable(mosi))
    else begin sva_fail_count++; $error("SP5: MOSI changed on a sampling edge"); end

  SP6_sclk_idle_at_cs_rise : assert property ($rose(&cs_n) |-> (sclk == cpol_l))
    else begin sva_fail_count++; $error("SP6: CS released while SCLK not at idle level"); end

  SP8_no_x_out : assert property (!$isunknown({sclk, mosi, cs_n, irq, pready}))
    else begin sva_fail_count++; $error("SP8: X/Z on a DUT output"); end

  // SP7: SCLK half period inside a word, measured in PCLK cycles
  int unsigned hp_cnt;
  bit          hp_valid;
  logic        sclk_q;
  always @(posedge pclk or negedge presetn) begin
    if (!presetn) sclk_q <= 1'b0;
    else          sclk_q <= sclk;
  end
  always @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      hp_cnt   <= 0;
      hp_valid <= 0;
    end else if (state != S_XFER) begin
      hp_cnt   <= 0;
      hp_valid <= 0;
    end else if (sclk != sclk_q) begin
      if (hp_valid) begin
        SP7_half_period : assert (hp_cnt + 1 == div_l + 1)
          else begin sva_fail_count++; $error("SP7: SCLK half period %0d cycles, expected %0d", hp_cnt + 1, div_l + 1); end
      end
      hp_cnt   <= 0;
      hp_valid <= 1;
    end else begin
      hp_cnt <= hp_cnt + 1;
    end
  end

  //--------------------------------------------------------------------------
  // Interrupt
  //--------------------------------------------------------------------------
  IN1_irq_function : assert property (irq == |(int_stat & int_en))
    else begin sva_fail_count++; $error("IN1: irq does not match INT_STAT & INT_EN"); end

  generate
    for (genvar i = 0; i < NUM_INT; i++) begin : g_int
      IN2_event_sets_status : assert property (int_set[i] |=> int_stat[i])
        else begin sva_fail_count++; $error("IN2: interrupt event %0d lost", i); end
    end
  endgenerate

  //--------------------------------------------------------------------------
  // Cover properties (scenarios we want to see at least once)
  //--------------------------------------------------------------------------
  CV_wait_state   : cover property (access && !pready);
  CV_slverr       : cover property (pslverr);
  CV_b2b_transfer : cover property ((access && pready) ##1 (psel && !penable));
  CV_mode0        : cover property ($fell(cs_n[0]) && !cfg_cpol);
  CV_mode_cpol1   : cover property ($fell(&cs_n) && cfg_cpol);
  CV_irq          : cover property ($rose(irq));
  CV_burst        : cover property ((state == 3'd3) ##1 (state == 3'd1));   // DONE -> SETUP
  CV_set_and_clr  : cover property (int_set[INT_DONE] && access && pready && pwrite &&
                                    paddr == ADDR_INT_STAT && pwdata[INT_DONE]);

endmodule : apb_spi_sva


