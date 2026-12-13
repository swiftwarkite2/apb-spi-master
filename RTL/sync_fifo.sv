//------------------------------------------------------------------------------
// sync_fifo.sv
// Author : Madhumitha
// Synchronous FIFO with show-ahead read data, used for both TX and RX paths.
//  - push is ignored when full, pop is ignored when empty
//  - flush clears the FIFO and has priority over push/pop in the same cycle
//------------------------------------------------------------------------------
`timescale 1ns/1ps

module sync_fifo #(
  parameter int WIDTH = 32,
  parameter int DEPTH = 8          // must be a power of 2
) (
  input  logic                     clk,
  input  logic                     rst_n,
  input  logic                     flush,
  input  logic                     push,
  input  logic [WIDTH-1:0]         wdata,
  input  logic                     pop,
  output logic [WIDTH-1:0]         rdata,   // data at the head (show-ahead)
  output logic                     full,
  output logic                     empty,
  output logic [$clog2(DEPTH):0]   level
);

  localparam int AW = $clog2(DEPTH);

  logic [WIDTH-1:0] mem [DEPTH];
  logic [AW:0]      wptr, rptr;   // one extra bit to tell full from empty

  logic do_push, do_pop;
  assign do_push = push && !full;
  assign do_pop  = pop  && !empty;

  // Pointers
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wptr <= '0;
      rptr <= '0;
    end else if (flush) begin
      wptr <= '0;
      rptr <= '0;
    end else begin
      if (do_push) wptr <= wptr + 1'b1;
      if (do_pop)  rptr <= rptr + 1'b1;
    end
  end

  // Storage (no reset needed)
  always_ff @(posedge clk) begin
    if (do_push && !flush) mem[wptr[AW-1:0]] <= wdata;
  end

  assign level = wptr - rptr;
  assign full  = (level == (AW+1)'(DEPTH));
  assign empty = (level == '0);
  assign rdata = mem[rptr[AW-1:0]];

  // Elaboration check
  initial begin
    if ((1 << AW) != DEPTH)
      $fatal(1, "sync_fifo: DEPTH (%0d) must be a power of 2", DEPTH);
  end

endmodule : sync_fifo
