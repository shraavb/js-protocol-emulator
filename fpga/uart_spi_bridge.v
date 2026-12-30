// UART -> host SPI bridge, so a PC can drive the emulator's SPI host port over the Arty's USB cable.
//
// Protocol (8N1, default 1 Mbaud at 60 MHz): the PC sends 2 bytes {rw|addr[6:0]}, {data}.
// The bridge runs one host-port SPI transaction (mode 0, sclk = clk/(2*HALF)) and replies with
// 1 byte: the data returned by the chip during the second byte (meaningful for reads).
// Every transaction, read or write, gets exactly one reply byte, so the PC can pipeline writes
// and count replies.
`default_nettype none
module uart_spi_bridge #(
    parameter CLKS_PER_BIT = 60,   // 60 MHz / 1 Mbaud
    parameter HALF = 8             // clocks per SCLK half period (same as test/test.py)
) (
    input  wire clk,
    input  wire rst_n,
    input  wire rxd,
    output reg  txd,
    output reg  sclk,
    output wire mosi,
    output reg  cs_n,
    input  wire miso,
    output reg  busy
);
  // ---------------- UART receiver ----------------
  reg [1:0] rx_sync;
  always @(posedge clk) rx_sync <= {rx_sync[0], rxd};
  wire rx_i = rx_sync[1];

  reg [1:0]  rx_state;            // 0 idle, 1 start, 2 data, 3 stop
  reg [15:0] rx_cnt;
  reg [2:0]  rx_bit;
  reg [7:0]  rx_sh;
  reg        rx_valid;
  reg [7:0]  rx_byte;
  always @(posedge clk) begin
    rx_valid <= 1'b0;
    if (!rst_n) begin
      rx_state <= 0; rx_cnt <= 0; rx_bit <= 0;
    end else case (rx_state)
      0: if (!rx_i) begin rx_state <= 1; rx_cnt <= 0; end
      1: if (rx_cnt == CLKS_PER_BIT/2 - 1) begin       // middle of the start bit
           rx_cnt <= 0;
           if (!rx_i) begin rx_state <= 2; rx_bit <= 0; end else rx_state <= 0;
         end else rx_cnt <= rx_cnt + 1'b1;
      2: if (rx_cnt == CLKS_PER_BIT - 1) begin
           rx_cnt <= 0; rx_sh <= {rx_i, rx_sh[7:1]};
           if (rx_bit == 7) rx_state <= 3; else rx_bit <= rx_bit + 1'b1;
         end else rx_cnt <= rx_cnt + 1'b1;
      3: if (rx_cnt == CLKS_PER_BIT - 1) begin          // middle of the stop bit
           rx_cnt <= 0; rx_state <= 0; rx_byte <= rx_sh; rx_valid <= 1'b1;
         end else rx_cnt <= rx_cnt + 1'b1;
    endcase
  end

  // ---------------- UART transmitter ----------------
  reg        tx_busy;
  reg [9:0]  tx_sh;
  reg [15:0] tx_cnt;
  reg [3:0]  tx_bit;
  reg        tx_go;
  reg [7:0]  tx_data;
  always @(posedge clk) begin
    if (!rst_n) begin
      txd <= 1'b1; tx_busy <= 1'b0; tx_cnt <= 0; tx_bit <= 0;
    end else if (!tx_busy) begin
      txd <= 1'b1;
      if (tx_go) begin
        tx_sh <= {1'b1, tx_data, 1'b0}; tx_busy <= 1'b1; tx_cnt <= 0; tx_bit <= 0;
      end
    end else begin
      txd <= tx_sh[0];
      if (tx_cnt == CLKS_PER_BIT - 1) begin
        tx_cnt <= 0; tx_sh <= {1'b1, tx_sh[9:1]};
        if (tx_bit == 9) tx_busy <= 1'b0; else tx_bit <= tx_bit + 1'b1;
      end else tx_cnt <= tx_cnt + 1'b1;
    end
  end

  // ---------------- SPI transaction engine ----------------
  localparam S_CMD = 0, S_DATA = 1, S_SETUP = 2, S_LOW = 3, S_HIGH = 4, S_END = 5, S_CSH = 6, S_REPLY = 7;
  reg [2:0]  st;
  reg [15:0] sh;
  reg [7:0]  rx_miso;
  reg [4:0]  bitn;
  reg [7:0]  t;
  assign mosi = sh[15];

  always @(posedge clk) begin
    tx_go <= 1'b0;
    if (!rst_n) begin
      st <= S_CMD; sclk <= 1'b0; cs_n <= 1'b1; busy <= 1'b0; sh <= 16'd0; t <= 0; bitn <= 0;
    end else case (st)
      S_CMD:  if (rx_valid) begin sh[15:8] <= rx_byte; st <= S_DATA; end
      S_DATA: if (rx_valid) begin
                sh[7:0] <= rx_byte; cs_n <= 1'b0; busy <= 1'b1; t <= 0; bitn <= 0; st <= S_SETUP;
              end
      S_SETUP: if (t == HALF - 1) begin t <= 0; st <= S_LOW; end else t <= t + 1'b1;
      S_LOW:   begin
                 sclk <= 1'b0;
                 if (t == HALF - 1) begin t <= 0; sclk <= 1'b1; st <= S_HIGH; end else t <= t + 1'b1;
               end
      S_HIGH:  begin
                 if (t == HALF/2) rx_miso <= {rx_miso[6:0], miso};
                 if (t == HALF - 1) begin
                   t <= 0; sclk <= 1'b0; sh <= {sh[14:0], 1'b0}; bitn <= bitn + 1'b1;
                   st <= (bitn == 15) ? S_END : S_LOW;
                 end else t <= t + 1'b1;
               end
      S_END:   if (t == HALF - 1) begin t <= 0; cs_n <= 1'b1; st <= S_CSH; end else t <= t + 1'b1;
      S_CSH:   if (t == HALF - 1) begin t <= 0; tx_data <= rx_miso; tx_go <= 1'b1; st <= S_REPLY; end
               else t <= t + 1'b1;
      S_REPLY: begin busy <= 1'b0; st <= S_CMD; end
      default: st <= S_CMD;
    endcase
  end
endmodule
