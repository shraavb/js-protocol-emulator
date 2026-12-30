// Self-checking test of uart_spi_bridge + the chip, no Xilinx primitives.
//   python3 gen_tx.py 1000 600 tx.hex ;  iverilog ... ; vvp   (see run_tb.sh)
`timescale 1ns/1ps
`default_nettype none
module tb_bridge;
  parameter N = 0;                  // number of transactions in tx.hex (set by run_tb.sh)
  parameter HI = 1000, LO = 600;
  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  reg rxd = 1; wire txd;
  wire h_sclk, h_mosi, h_cs_n, h_busy;
  wire [7:0] uo_out, uio_out, uio_oe;
  uart_spi_bridge #(.CLKS_PER_BIT(60), .HALF(8)) br (.clk(clk), .rst_n(rst_n), .rxd(rxd), .txd(txd),
      .sclk(h_sclk), .mosi(h_mosi), .cs_n(h_cs_n), .miso(uo_out[0]), .busy(h_busy));
  tt_um_shraavb_js_emulator dut (.ui_in({5'b0, h_cs_n, h_mosi, h_sclk}), .uo_out(uo_out), .uio_in(8'h00),
      .uio_out(uio_out), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

  reg [7:0] tx [0:2*N-1];
  integer i, b;
  task send(input [7:0] v);
    begin
      rxd = 0; repeat (60) @(posedge clk);
      for (b = 0; b < 8; b = b + 1) begin rxd = v[b]; repeat (60) @(posedge clk); end
      rxd = 1; repeat (60) @(posedge clk);
    end
  endtask

  // UART reply monitor
  reg [7:0] replies [0:N-1];
  integer nrep = 0, k;
  reg [7:0] rv;
  initial forever begin
    @(negedge txd);
    repeat (90) @(posedge clk);                       // middle of bit 0
    for (k = 0; k < 8; k = k + 1) begin rv[k] = txd; repeat (60) @(posedge clk); end
    replies[nrep] = rv; nrep = nrep + 1;
  end

  // edge interval monitor on pad uo_out[4]
  integer cyc = 0, last = 0, nedge = 0, bad = 0;
  reg started = 0;
  reg prev = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (uo_out[4] !== prev) begin
      if (started) begin
        if (prev === 1'b1 && cyc - last != HI) begin bad = bad + 1; $display("high interval %0d, want %0d", cyc - last, HI); end
        if (prev === 1'b0 && cyc - last != LO) begin bad = bad + 1; $display("low interval %0d, want %0d", cyc - last, LO); end
        nedge = nedge + 1;
      end
      if (uo_out[4] === 1'b1) started = 1;   // measure from the first rising edge on
      last <= cyc; prev <= uo_out[4];
    end
  end

  initial begin
    $readmemh("tx.hex", tx);
    repeat (20) @(posedge clk); rst_n = 1; repeat (10) @(posedge clk);
    for (i = 0; i < 2*N; i = i + 1) send(tx[i]);
    repeat ((HI + LO) * 6) @(posedge clk);
    if (nrep != N) begin $display("FAIL: %0d replies, want %0d", nrep, N); $finish; end
    if (replies[0] !== 8'h5E) begin $display("FAIL: ID read returned %02x", replies[0]); $finish; end
    if (nedge < 8 || bad != 0) begin $display("FAIL: %0d edges, %0d bad intervals", nedge, bad); $finish; end
    $display("PASS: ID 0x5E via UART bridge, %0d replies, %0d blink edges all exactly %0d/%0d clocks", nrep, nedge, HI, LO);
    $finish;
  end
endmodule
