/* SPI mode-0 slave used as the host/program-load port.
   Transaction: byte0 = {rw, addr[6:0]} (rw=1 write), byte1 = data (written by the
   master on a write, returned by us on a read). cs_n framed. sclk must be <= clk/4. */
`default_nettype none
module host_spi (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       sclk,
    input  wire       mosi,
    input  wire       cs_n,
    output wire       miso,
    output reg        wr,        // 1-cycle pulse: write h_wdata to h_addr
    output reg        rd,        // 1-cycle pulse: read of h_addr completed (pop side effects)
    output reg  [6:0] addr,
    output reg  [7:0] wdata,
    input  wire [7:0] rdata      // combinational read value for current addr
);
  reg [2:0] sclk_s, mosi_s, cs_s;
  always @(posedge clk) begin
    sclk_s <= {sclk_s[1:0], sclk};
    mosi_s <= {mosi_s[1:0], mosi};
    cs_s   <= {cs_s[1:0], cs_n};
  end
  wire rise = (sclk_s[2:1] == 2'b01);
  wire fall = (sclk_s[2:1] == 2'b10);
  wire cs_active = ~cs_s[1];

  reg [2:0] bitcnt;
  reg       byte_idx;   // 0 = command byte, 1 = data byte
  reg       is_write;
  reg [7:0] shin, shout;
  reg       dfirst;

  assign miso = cs_active ? shout[7] : 1'b0;

  always @(posedge clk) begin
    wr <= 1'b0;
    rd <= 1'b0;
    if (!rst_n || !cs_active) begin
      bitcnt   <= 3'd0;
      byte_idx <= 1'b0;
      dfirst   <= 1'b1;
      shout    <= 8'h00;
    end else begin
      if (rise) begin
        shin   <= {shin[6:0], mosi_s[1]};
        bitcnt <= bitcnt + 3'd1;
        if (bitcnt == 3'd7) begin
          if (!byte_idx) begin
            byte_idx <= 1'b1;
            is_write <= shin[6];
            addr     <= {shin[5:0], mosi_s[1]};
            dfirst   <= 1'b1;
          end else begin
            if (is_write) begin
              wr    <= 1'b1;
              wdata <= {shin[6:0], mosi_s[1]};
            end else begin
              rd <= 1'b1;
            end
          end
        end
      end
      if (fall && byte_idx) begin
        if (dfirst) begin
          shout  <= rdata;
          dfirst <= 1'b0;
        end else begin
          shout <= {shout[6:0], 1'b0};
        end
      end
    end
  end
endmodule
