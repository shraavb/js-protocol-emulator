/* 4-entry x 8-bit synchronous FIFO. Push when full / pop when empty are ignored. */
`default_nettype none
module fifo4 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       push,
    input  wire [7:0] wdata,
    input  wire       pop,
    output wire [7:0] rdata,   // head entry (valid when !empty)
    output wire       empty,
    output wire       full
);
  reg [7:0] mem0, mem1, mem2, mem3;
  reg [1:0] wp, rp;
  reg [2:0] cnt;

  assign empty = (cnt == 3'd0);
  assign full  = (cnt == 3'd4);
  assign rdata = (rp == 2'd0) ? mem0 : (rp == 2'd1) ? mem1 : (rp == 2'd2) ? mem2 : mem3;

  wire do_push = push & ~full;
  wire do_pop  = pop & ~empty;

  always @(posedge clk) begin
    if (!rst_n) begin
      wp  <= 2'd0;
      rp  <= 2'd0;
      cnt <= 3'd0;
    end else begin
      if (do_push) wp <= wp + 2'd1;
      if (do_pop) rp <= rp + 2'd1;
      cnt <= cnt + {2'b0, do_push} - {2'b0, do_pop};
    end
    if (do_push) begin
      case (wp)
        2'd0: mem0 <= wdata;
        2'd1: mem1 <= wdata;
        2'd2: mem2 <= wdata;
        default: mem3 <= wdata;
      endcase
    end
  end
endmodule
