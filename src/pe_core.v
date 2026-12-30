/* PE-1: a small deterministic protocol-emulation core.
   16-bit instructions, one instruction per clock, no interrupts, no caches.
   Instruction: [15:12] op, [11:10] post-delay (extra stall cycles), [9:0] operand.
   See docs/isa.md. */
`default_nettype none
module pe_core #(
    parameter AW = 6
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          run,
    input  wire [15:0]   pins_in,
    // program memory write port (host)
    // host write port for program memory (only while the core is held in reset)
    input  wire          imem_we,
    input  wire [AW-1:0] imem_waddr,
    input  wire [15:0]   imem_wdata,
    // SRAM macro interface (macro instantiated in the parent so it can be placed by name)
    output wire          sram_wen,
    output wire          sram_ren,
    output wire [AW-1:0] sram_addr,
    output wire [15:0]   sram_din,
    input  wire [15:0]   sram_dout,
    // host FIFO ports
    input  wire          tx_push,
    input  wire [7:0]    tx_wdata,
    input  wire          rx_pop,
    output wire [7:0]    rx_rdata,
    output wire          tx_empty,
    output wire          tx_full,
    output wire          rx_empty,
    output wire          rx_full,
    // static configuration (see host register map)
    input  wire [31:0]   cfg,
    // shared IRQ flags
    input  wire [3:0]    irq_flags,
    output reg  [3:0]    irq_set,
    output reg  [3:0]    irq_clr,
    // virtual port (mapped to pads by the pin crossbar)
    output reg  [7:0]    pout,
    output reg  [7:0]    pdir,
    output reg           halted
);
  // ---------------- configuration ----------------
  wire [3:0] out_cnt   = cfg[3:0];
  wire [2:0] out_base  = cfg[6:4];
  wire [3:0] set_cnt   = cfg[11:8];
  wire [2:0] set_base  = cfg[14:12];
  wire [3:0] jmp_pin   = cfg[19:16];
  wire [3:0] in_base   = cfg[23:20];
  wire       out_shl   = cfg[24];
  wire       in_shl    = cfg[25];
  wire       autopull  = cfg[26];
  wire       autopush  = cfg[27];

  // ---------------- state ----------------
  reg [AW-1:0] pc;
  reg [AW-1:0] pc_next;
  reg [7:0] x, y, osr, isr;
  reg [3:0] osr_cnt, isr_cnt;
  reg [9:0] dcnt;


  // ---------------- FIFOs ----------------
  wire [7:0] tx_head;
  reg  tx_pop;
  reg  rx_push;
  reg  [7:0] rx_wdata;
  fifo4 u_tx (.clk(clk), .rst_n(rst_n), .push(tx_push), .wdata(tx_wdata), .pop(tx_pop),
              .rdata(tx_head), .empty(tx_empty), .full(tx_full));
  fifo4 u_rx (.clk(clk), .rst_n(rst_n), .push(rx_push), .wdata(rx_wdata), .pop(rx_pop),
              .rdata(rx_rdata), .empty(rx_empty), .full(rx_full));

  // ---------------- decode ----------------
  // Registered-read SRAM fetch: the macro latches sram_addr at the clock edge and
  // presents imem[sram_addr] during the next cycle, so we address it with pc_next
  // and instr is always imem[pc].  Reads repeat while stalled (pc_next == pc).
  assign sram_wen  = imem_we;
  assign sram_ren  = ~imem_we;
  assign sram_addr = imem_we ? imem_waddr : pc_next;
  assign sram_din  = imem_wdata;
  wire [15:0] instr = sram_dout;
  wire [3:0]  op    = instr[15:12];
  wire [1:0]  dly   = instr[11:10];
  wire [9:0]  opr   = instr[9:0];

  localparam OP_JMP = 4'd0, OP_WAIT = 4'd1, OP_DELAY = 4'd2, OP_SET = 4'd3, OP_OUT = 4'd4,
             OP_IN = 4'd5, OP_PP = 4'd6, OP_MOV = 4'd7, OP_ALU = 4'd8, OP_LDI = 4'd9,
             OP_IRQ = 4'd10, OP_HALT = 4'd11;

  // shift count 1..8 (0 or >8 means 8)
  wire [3:0] n = (opr[3:0] == 4'd0 || opr[3:0] > 4'd8) ? 4'd8 : opr[3:0];
  wire [7:0] nmask = (8'd1 << n) - 8'd1;   // n==8 -> 0xFF

  // helpers: write 'val' into 'old' at [base +: cnt]
  function [7:0] pinw(input [7:0] old, input [7:0] val, input [2:0] base, input [3:0] cnt);
    reg [15:0] m;
    begin
      m = ((16'd1 << cnt) - 16'd1) << base;
      pinw = (old & ~m[7:0]) | ((({8'd0, val}) << base) & m[7:0]);
    end
  endfunction

  function [7:0] brev(input [7:0] v);
    brev = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
  endfunction

  wire [15:0] pins_sh = pins_in >> in_base;
  wire [7:0]  pins8   = pins_sh[7:0];

  // ---------------- OUT ----------------
  wire       use_fifo = autopull & (osr_cnt == 4'd0);
  wire [7:0] osr_e    = use_fifo ? tx_head : osr;
  wire [3:0] cnt_e    = use_fifo ? 4'd8 : osr_cnt;
  wire [7:0] out_data = out_shl ? (osr_e >> (4'd8 - n)) : (osr_e & nmask);
  wire [7:0] osr_o    = out_shl ? (osr_e << n) : (osr_e >> n);
  wire [3:0] cnt_o    = (cnt_e > n) ? (cnt_e - n) : 4'd0;

  // ---------------- IN ----------------
  reg  [7:0] in_src;
  always @* begin
    case (opr[9:7])
      3'd0: in_src = pins8;
      3'd1: in_src = x;
      3'd2: in_src = y;
      3'd3: in_src = 8'd0;
      default: in_src = osr;
    endcase
  end
  wire [7:0]  in_data = in_src & nmask;
  wire [15:0] isr_r   = ({8'd0, isr} >> n) | ({8'd0, in_data} << (4'd8 - n));
  wire [15:0] isr_l   = ({8'd0, isr} << n) | {8'd0, in_data};
  wire [7:0]  isr_i   = in_shl ? isr_l[7:0] : isr_r[7:0];
  wire [4:0]  isr_sum = {1'b0, isr_cnt} + {1'b0, n};
  wire [3:0]  isr_cnt_i = (isr_sum > 5'd8) ? 4'd8 : isr_sum[3:0];
  wire        in_fills  = (isr_sum >= 5'd8);

  // ---------------- MOV ----------------
  reg [7:0] mov_src;
  always @* begin
    case (opr[4:2])
      3'd0: mov_src = pins8;
      3'd1: mov_src = x;
      3'd2: mov_src = y;
      3'd3: mov_src = 8'd0;
      3'd4: mov_src = isr;
      3'd5: mov_src = osr;
      default: mov_src = {6'd0, tx_empty, rx_full};
    endcase
  end
  wire [7:0] mov_val = (opr[6:5] == 2'd1) ? ~mov_src : (opr[6:5] == 2'd2) ? brev(mov_src) : mov_src;

  // ---------------- ALU ----------------
  wire       alu_dy = opr[9];
  wire [7:0] alu_a  = alu_dy ? y : x;
  wire [7:0] alu_b  = opr[5] ? {3'd0, opr[4:0]} : (alu_dy ? x : y);
  reg  [7:0] alu_r;
  always @* begin
    case (opr[8:6])
      3'd0: alu_r = alu_a + alu_b;
      3'd1: alu_r = alu_a - alu_b;
      3'd2: alu_r = alu_a & alu_b;
      3'd3: alu_r = alu_a | alu_b;
      3'd4: alu_r = alu_a ^ alu_b;
      3'd5: alu_r = alu_a << 1;
      3'd6: alu_r = alu_a >> 1;
      default: alu_r = ~alu_a;
    endcase
  end

  // ---------------- JMP ----------------
  wire jpin = pins_in[jmp_pin];
  reg  jtake;
  always @* begin
    case (opr[9:7])
      3'd0: jtake = 1'b1;
      3'd1: jtake = (x != 8'd0);
      3'd2: jtake = (y != 8'd0);
      3'd3: jtake = (x == y);
      3'd4: jtake = jpin;
      3'd5: jtake = ~jpin;
      3'd6: jtake = (osr_cnt != 4'd0);
      default: jtake = (x < y);
    endcase
  end

  // ---------------- WAIT ----------------
  wire wait_pin_ok = (pins_in[opr[3:0]] == opr[8]);
  wire wait_irq_ok = (irq_flags[opr[1:0]] == opr[8]);
  wire wait_ok     = opr[9] ? wait_irq_ok : wait_pin_ok;

  // ---------------- stall / exec ----------------
  wire st_wait = (op == OP_WAIT) & ~wait_ok;
  wire st_out  = (op == OP_OUT) & use_fifo & tx_empty;
  wire st_in   = (op == OP_IN) & autopush & in_fills & rx_full;
  wire st_push = (op == OP_PP) & ~opr[9] & opr[8] & rx_full;
  wire st_pull = (op == OP_PP) & opr[9] & opr[8] & tx_empty;
  wire stall   = st_wait | st_out | st_in | st_push | st_pull;
  wire go      = run & ~halted & (dcnt == 10'd0);
  wire exec    = go & ~stall;

  // FIFO / IRQ side effects (combinational)
  always @* begin
    tx_pop   = 1'b0;
    rx_push  = 1'b0;
    rx_wdata = isr;
    irq_set  = 4'd0;
    irq_clr  = 4'd0;
    if (exec) begin
      case (op)
        OP_OUT: tx_pop = use_fifo;
        OP_IN: begin
          if (autopush & in_fills) begin
            rx_push  = 1'b1;
            rx_wdata = isr_i;
          end
        end
        OP_PP: begin
          if (opr[9]) tx_pop = ~tx_empty;
          else begin
            rx_push  = ~rx_full;
            rx_wdata = isr;
          end
        end
        OP_WAIT: if (opr[9] & opr[8]) irq_clr[opr[1:0]] = 1'b1;
        OP_IRQ: begin
          if (opr[8]) irq_clr[opr[1:0]] = 1'b1;
          else irq_set[opr[1:0]] = 1'b1;
        end
        default: ;
      endcase
    end
  end

  // ---------------- next PC (combinational; also the SRAM read address) ----------------
  always @* begin
    pc_next = pc;
    if (!rst_n) pc_next = {AW{1'b0}};
    else if (run & ~halted & (dcnt != 10'd0)) pc_next = pc;
    else if (exec) begin
      pc_next = pc + {{(AW-1){1'b0}}, 1'b1};
      case (op)
        OP_JMP: if (jtake) pc_next = opr[AW-1:0];
        OP_OUT: if (opr[9:7] == 3'd5) pc_next = out_data[AW-1:0];
        OP_MOV: if (opr[9:7] == 3'd5) pc_next = mov_val[AW-1:0];
        default: ;
      endcase
    end
  end
  always @(posedge clk) pc <= pc_next;

  // ---------------- sequential ----------------
  always @(posedge clk) begin
    if (!rst_n) begin
      x       <= 8'd0;
      y       <= 8'd0;
      osr     <= 8'd0;
      isr     <= 8'd0;
      osr_cnt <= 4'd0;
      isr_cnt <= 4'd0;
      dcnt    <= 10'd0;
      pout    <= 8'd0;
      pdir    <= 8'd0;
      halted  <= 1'b0;
    end else if (run & ~halted & (dcnt != 10'd0)) begin
      dcnt <= dcnt - 10'd1;
    end else if (exec) begin
      dcnt <= {8'd0, dly};
      case (op)
        OP_JMP: begin
          if (opr[9:7] == 3'd1) x <= x - 8'd1;
          if (opr[9:7] == 3'd2) y <= y - 8'd1;
        end
        OP_WAIT: ;
        OP_DELAY: dcnt <= (opr == 10'd0) ? 10'd0 : (opr - 10'd1);
        OP_SET: begin
          case (opr[9:8])
            2'd0: pout <= pinw(pout, opr[7:0], set_base, set_cnt);
            2'd1: pdir <= pinw(pdir, opr[7:0], set_base, set_cnt);
            2'd2: x <= opr[7:0];
            default: y <= opr[7:0];
          endcase
        end
        OP_OUT: begin
          osr     <= osr_o;
          osr_cnt <= cnt_o;
          case (opr[9:7])
            3'd0: pout <= pinw(pout, out_data, out_base, n);
            3'd1: pdir <= pinw(pdir, out_data, out_base, n);
            3'd2: x <= out_data;
            3'd3: y <= out_data;
            3'd6: begin isr <= out_data; isr_cnt <= n; end
            default: ;
          endcase
        end
        OP_IN: begin
          if (autopush & in_fills) begin
            isr     <= 8'd0;
            isr_cnt <= 4'd0;
          end else begin
            isr     <= isr_i;
            isr_cnt <= isr_cnt_i;
          end
        end
        OP_PP: begin
          if (opr[9]) begin  // PULL
            if (!tx_empty) begin osr <= tx_head; osr_cnt <= 4'd8; end
            else if (!opr[8]) begin osr <= x; osr_cnt <= 4'd8; end
          end else begin     // PUSH
            if (!rx_full) begin isr <= 8'd0; isr_cnt <= 4'd0; end
          end
        end
        OP_MOV: begin
          case (opr[9:7])
            3'd0: pout <= pinw(pout, mov_val, out_base, out_cnt);
            3'd1: x <= mov_val;
            3'd2: y <= mov_val;
            3'd3: begin isr <= mov_val; isr_cnt <= 4'd0; end
            3'd4: begin osr <= mov_val; osr_cnt <= 4'd8; end
            default: ;
          endcase
        end
        OP_ALU: begin
          if (alu_dy) y <= alu_r; else x <= alu_r;
        end
        OP_LDI: begin
          if (opr[9:8] == 2'd0) begin osr <= opr[7:0]; osr_cnt <= 4'd8; end
          else begin isr <= opr[7:0]; isr_cnt <= 4'd0; end
        end
        OP_HALT: halted <= 1'b1;
        default: ;
      endcase
    end
  end
endmodule
