// Black-box declaration of the IHP 64x16 SRAM macro for synthesis/lint.
// Layout comes from the PDK (MACROS in src/config.json); simulation uses the
// IHP behavioural model in test/sram_model, so this is skipped when SIM is set.
`default_nettype none
`ifndef SIM
(* blackbox *)
module RM_IHPSG13_1P_64x16_c2 (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [5:0]  A_ADDR,
    input  wire [15:0] A_DIN,
    input  wire        A_DLY,
    output wire [15:0] A_DOUT
);
endmodule
`endif
