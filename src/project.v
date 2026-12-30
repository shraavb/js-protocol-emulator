/*
 * Reprogrammable protocol emulator: 4 deterministic PE-1 cores, shared pin crossbar,
 * SPI host port for program load. See docs/isa.md and docs/architecture.md.
 * SPDX-License-Identifier: Apache-2.0
 */
`default_nettype none

module tt_um_shraavb_js_emulator (
    input  wire [7:0] ui_in,    // ui[0]=host SCLK ui[1]=host MOSI ui[2]=host CS_N; ui[7:3] protocol inputs
    output wire [7:0] uo_out,   // uo[0]=host MISO; uo[7:1] protocol outputs
    input  wire [7:0] uio_in,   // protocol inputs
    output wire [7:0] uio_out,  // protocol outputs
    output wire [7:0] uio_oe,   // protocol output enables
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
  localparam NC = 4;   // number of cores
  localparam AW = 6;   // program words per core = 2**AW

  // ------------- host port -------------
  wire        h_wr, h_rd;
  wire [6:0]  h_addr;
  wire [7:0]  h_wdata;
  reg  [7:0]  h_rdata;
  wire        miso;
  host_spi u_host (.clk(clk), .rst_n(rst_n), .sclk(ui_in[0]), .mosi(ui_in[1]), .cs_n(ui_in[2]),
                   .miso(miso), .wr(h_wr), .rd(h_rd), .addr(h_addr), .wdata(h_wdata), .rdata(h_rdata));

  // ------------- global registers -------------
  reg  [3:0]  run;
  reg  [3:0]  core_hold;          // hold core in reset (also clears its FIFOs)
  reg  [3:0]  irq_flags;
  reg  [7:0]  imem_a;             // {core[1:0], word[5:0]}
  reg  [7:0]  imem_lo;
  reg  [31:0] cfg [0:NC-1];
  reg  [5:0]  pmap [0:15];        // {en, core[1:0], bit[2:0]}

  wire [3:0] irq_set_c [0:NC-1];
  wire [3:0] irq_clr_c [0:NC-1];
  wire [3:0] irq_set_all = irq_set_c[0] | irq_set_c[1] | irq_set_c[2] | irq_set_c[3];
  wire [3:0] irq_clr_all = irq_clr_c[0] | irq_clr_c[1] | irq_clr_c[2] | irq_clr_c[3];

  wire [15:0] pins_in = {uio_in, ui_in};

  // per-core signals
  wire [7:0] c_pout [0:NC-1];
  wire [7:0] c_pdir [0:NC-1];
  wire [7:0] c_rx   [0:NC-1];
  wire [NC-1:0] c_txe, c_txf, c_rxe, c_rxf, c_halt;

  // SRAM macros, one per core. Plain (bracket-free) instance names are referenced by
  // MACROS and PDN_MACRO_CONNECTIONS in src/config.json.
  wire [NC-1:0]    s_wen, s_ren;
  wire [NC*AW-1:0] s_addr;
  wire [NC*16-1:0] s_din, s_dout;
  RM_IHPSG13_1P_64x16_c2 u_imem0 (
      .A_CLK(clk), .A_MEN(1'b1), .A_WEN(s_wen[0]), .A_REN(s_ren[0]),
      .A_ADDR(s_addr[0*AW +: AW]), .A_DIN(s_din[0*16 +: 16]), .A_DLY(1'b1),
      .A_DOUT(s_dout[0*16 +: 16]));
  RM_IHPSG13_1P_64x16_c2 u_imem1 (
      .A_CLK(clk), .A_MEN(1'b1), .A_WEN(s_wen[1]), .A_REN(s_ren[1]),
      .A_ADDR(s_addr[1*AW +: AW]), .A_DIN(s_din[1*16 +: 16]), .A_DLY(1'b1),
      .A_DOUT(s_dout[1*16 +: 16]));
  RM_IHPSG13_1P_64x16_c2 u_imem2 (
      .A_CLK(clk), .A_MEN(1'b1), .A_WEN(s_wen[2]), .A_REN(s_ren[2]),
      .A_ADDR(s_addr[2*AW +: AW]), .A_DIN(s_din[2*16 +: 16]), .A_DLY(1'b1),
      .A_DOUT(s_dout[2*16 +: 16]));
  RM_IHPSG13_1P_64x16_c2 u_imem3 (
      .A_CLK(clk), .A_MEN(1'b1), .A_WEN(s_wen[3]), .A_REN(s_ren[3]),
      .A_ADDR(s_addr[3*AW +: AW]), .A_DIN(s_din[3*16 +: 16]), .A_DLY(1'b1),
      .A_DOUT(s_dout[3*16 +: 16]));

  genvar gc;
  generate
    for (gc = 0; gc < NC; gc = gc + 1) begin : g_core
      wire we_i  = h_wr & (h_addr == 7'h04) & (imem_a[7:6] == gc);
      wire tx_pu = h_wr & (h_addr == (7'h18 + gc));
      wire rx_po = h_rd & (h_addr == (7'h1C + gc));
      pe_core #(.AW(AW)) u_core (
          .sram_wen(s_wen[gc]), .sram_ren(s_ren[gc]), .sram_addr(s_addr[gc*AW +: AW]), .sram_din(s_din[gc*16 +: 16]), .sram_dout(s_dout[gc*16 +: 16]),
          .clk(clk), .rst_n(rst_n & ~core_hold[gc]), .run(run[gc]), .pins_in(pins_in),
          .imem_we(we_i), .imem_waddr(imem_a[AW-1:0]), .imem_wdata({h_wdata, imem_lo}),
          .tx_push(tx_pu), .tx_wdata(h_wdata), .rx_pop(rx_po), .rx_rdata(c_rx[gc]),
          .tx_empty(c_txe[gc]), .tx_full(c_txf[gc]), .rx_empty(c_rxe[gc]), .rx_full(c_rxf[gc]),
          .cfg(cfg[gc]), .irq_flags(irq_flags), .irq_set(irq_set_c[gc]), .irq_clr(irq_clr_c[gc]),
          .pout(c_pout[gc]), .pdir(c_pdir[gc]), .halted(c_halt[gc]));
    end
  endgenerate

  // ------------- host register writes -------------
  integer i;
  wire [6:0] a = h_addr;
  always @(posedge clk) begin
    if (!rst_n) begin
      run       <= 4'd0;
      core_hold <= 4'd0;
      irq_flags <= 4'd0;
      imem_a    <= 8'd0;
      imem_lo   <= 8'd0;
      for (i = 0; i < NC; i = i + 1) cfg[i] <= 32'd0;
      for (i = 0; i < 16; i = i + 1) pmap[i] <= 6'd0;
    end else begin
      irq_flags <= (irq_flags | irq_set_all) & ~irq_clr_all;
      if (h_wr) begin
        if (a == 7'h00) begin run <= h_wdata[3:0]; core_hold <= h_wdata[7:4]; end
        if (a == 7'h01) irq_flags <= h_wdata[3:0];
        if (a == 7'h02) imem_a <= h_wdata;
        if (a == 7'h03) imem_lo <= h_wdata;
        if (a == 7'h04) imem_a <= imem_a + 8'd1;   // auto-increment after the word write
        if (a >= 7'h08 && a < 7'h18) begin
          case (a[1:0])
            2'd0: cfg[a[3:2] - 2'd2][7:0]   <= h_wdata;
            2'd1: cfg[a[3:2] - 2'd2][15:8]  <= h_wdata;
            2'd2: cfg[a[3:2] - 2'd2][23:16] <= h_wdata;
            default: cfg[a[3:2] - 2'd2][31:24] <= h_wdata;
          endcase
        end
        if (a[6:4] == 3'd3) pmap[a[3:0]] <= h_wdata[5:0];   // 0x30..0x3F
      end
    end
  end

  // ------------- host register reads -------------
  always @* begin
    h_rdata = 8'h00;
    if (a == 7'h00) h_rdata = {core_hold, run};
    else if (a == 7'h01) h_rdata = {4'd0, irq_flags};
    else if (a == 7'h02) h_rdata = imem_a;
    else if (a >= 7'h08 && a < 7'h18) begin
      case (a[1:0])
        2'd0: h_rdata = cfg[a[3:2] - 2'd2][7:0];
        2'd1: h_rdata = cfg[a[3:2] - 2'd2][15:8];
        2'd2: h_rdata = cfg[a[3:2] - 2'd2][23:16];
        default: h_rdata = cfg[a[3:2] - 2'd2][31:24];
      endcase
    end
    else if (a >= 7'h1C && a < 7'h20) h_rdata = c_rx[a[1:0]];
    else if (a >= 7'h20 && a < 7'h24)
      h_rdata = {3'd0, c_halt[a[1:0]], c_rxf[a[1:0]], c_rxe[a[1:0]], c_txf[a[1:0]], c_txe[a[1:0]]};
    else if (a[6:4] == 3'd3) h_rdata = {2'd0, pmap[a[3:0]]};
    else if (a == 7'h7E) h_rdata = 8'h5E;   // ID
    else if (a == 7'h7F) h_rdata = 8'h01;   // version
  end

  // ------------- pin crossbar -------------
  reg [15:0] xo;     // crossbar output values for physical outputs p=0..15
  reg [15:0] xd;     // crossbar direction (only meaningful for p=8..15, the bidir pads)
  integer p;
  always @* begin
    xo = 16'd0;
    xd = 16'd0;
    for (p = 0; p < 16; p = p + 1) begin
      if (pmap[p][5]) begin
        xo[p] = c_pout[pmap[p][4:3]][pmap[p][2:0]];
        xd[p] = c_pdir[pmap[p][4:3]][pmap[p][2:0]];
      end
    end
  end

  assign uo_out  = {xo[7:1], miso};
  assign uio_out = xo[15:8];
  assign uio_oe  = xd[15:8];

  wire _unused = &{ena, xo[0], xd[7:0], 1'b0};
endmodule
