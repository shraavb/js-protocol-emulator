// Arty A7-100T wrapper for tt_um_shraavb_js_emulator.
//   clock : 100 MHz board clock -> MMCM -> 60 MHz (the Tiny Tapeout demo board clock)
//   reset : BTN0 (hold to reset), released synchronously
//   host  : USB-UART -> uart_spi_bridge -> the chip's SPI host port (ui_in[2:0], uo_out[0])
//   pads  : JA = uo_out[7:0] (outputs), JB[4:0] = ui_in[7:3] (inputs), JC = uio[7:0] (bidirectional)
//   debug : ILA probes dbg_pads and dbg_ctl on clk60 (inserted by build.tcl)
`default_nettype none
module arty_top (
    input  wire       clk100,
    input  wire [3:0] btn,
    output wire [3:0] led,
    input  wire       uart_txd_in,    // from the PC (named from the FTDI chip's side)
    output wire       uart_rxd_out,   // to the PC
    output wire [7:0] ja,
    input  wire [7:0] jb,
    inout  wire [7:0] jc
);
  // ---------------- clock and reset ----------------
  wire clkfb, clk60_raw, locked;
  (* keep = "true" *) wire clk60;
  MMCME2_BASE #(
      .BANDWIDTH("OPTIMIZED"), .DIVCLK_DIVIDE(1), .CLKFBOUT_MULT_F(6.0),   // VCO = 600 MHz
      .CLKIN1_PERIOD(10.0), .CLKOUT0_DIVIDE_F(10.0)                        // 60 MHz
  ) u_mmcm (
      .CLKIN1(clk100), .CLKFBIN(clkfb), .CLKFBOUT(clkfb), .CLKOUT0(clk60_raw),
      .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0));
  BUFG u_bufg (.I(clk60_raw), .O(clk60));

  wire rst_async_n = locked & ~btn[0];
  (* ASYNC_REG = "true" *) reg [3:0] rst_sr;
  always @(posedge clk60 or negedge rst_async_n)
    if (!rst_async_n) rst_sr <= 4'b0000; else rst_sr <= {rst_sr[2:0], 1'b1};
  wire rst_n = rst_sr[3];

  // ---------------- host bridge ----------------
  wire h_sclk, h_mosi, h_cs_n, h_busy;
  wire [7:0] uo_out, uio_out, uio_oe, uio_in;
  uart_spi_bridge #(.CLKS_PER_BIT(60), .HALF(8)) u_bridge (
      .clk(clk60), .rst_n(rst_n), .rxd(uart_txd_in), .txd(uart_rxd_out),
      .sclk(h_sclk), .mosi(h_mosi), .cs_n(h_cs_n), .miso(uo_out[0]), .busy(h_busy));

  // ---------------- the chip ----------------
  wire [7:0] ui_in = {jb[4:0], h_cs_n, h_mosi, h_sclk};
  tt_um_shraavb_js_emulator u_dut (
      .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
      .ena(1'b1), .clk(clk60), .rst_n(rst_n));

  assign ja = uo_out;
  genvar i;
  generate
    for (i = 0; i < 8; i = i + 1) begin : g_uio
      IOBUF u_io (.I(uio_out[i]), .O(uio_in[i]), .T(~uio_oe[i]), .IO(jc[i]));
    end
  endgenerate

  // ---------------- LEDs ----------------
  reg [25:0] hb;                       // ~0.9 Hz heartbeat
  always @(posedge clk60) hb <= hb + 1'b1;
  reg [20:0] act_bridge, act_pads;     // ~35 ms stretchers
  reg [7:1]  uo_prev;
  always @(posedge clk60) begin
    uo_prev <= uo_out[7:1];
    act_bridge <= h_busy ? {21{1'b1}} : (act_bridge != 0 ? act_bridge - 1'b1 : 21'd0);
    act_pads   <= (uo_prev != uo_out[7:1]) ? {21{1'b1}} : (act_pads != 0 ? act_pads - 1'b1 : 21'd0);
  end
  assign led = {act_pads != 0, act_bridge != 0, hb[25], locked};

  // ---------------- ILA probes (connected in build.tcl) ----------------
  // dbg_pads = {ui_in, uio_in, uo_out, uio_out, uio_oe}  -> bit 20 is uo_out[4], etc.
  (* mark_debug = "true", keep = "true" *) wire [39:0] dbg_pads = {ui_in, uio_in, uo_out, uio_out, uio_oe};
  (* mark_debug = "true", keep = "true" *) wire [7:0]  dbg_ctl  = {3'b000, rst_n, h_cs_n, h_sclk, h_mosi, uo_out[0]};
endmodule
