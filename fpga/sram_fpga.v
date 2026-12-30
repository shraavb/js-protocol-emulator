// FPGA stand-in for the IHP 64x16 SRAM macro (same ports and behaviour as test/sram_model:
// synchronous, registered read, write-through when WEN and REN are both high).
// Used only by the Arty build. The ASIC flow uses the real macro.
`default_nettype none
module RM_IHPSG13_1P_64x16_c2 (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [5:0]  A_ADDR,
    input  wire [15:0] A_DIN,
    input  wire        A_DLY,   // must be tied high on the ASIC; unused here
    output reg  [15:0] A_DOUT
);
  reg [15:0] mem [0:63];
  always @(posedge A_CLK) begin
    if (A_MEN && A_WEN) begin
      mem[A_ADDR] <= A_DIN;
      if (A_REN) A_DOUT <= A_DIN;
    end else if (A_MEN && A_REN) begin
      A_DOUT <= mem[A_ADDR];
    end
  end
endmodule
