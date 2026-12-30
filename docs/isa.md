# PE-1 instruction set (v0.1)

PE-1 is a deterministic protocol-emulation core: **one instruction per clock, no interrupts, no caches**, so
firmware can hit exact pin timing. It is inspired by the public ideas behind RP2040 PIO and TI PRU cores
(autopull/autopush shift registers, FIFOs, cycle-exact delays) with a small ALU added.

## State (per core)
| Name | Width | Notes |
|---|---|---|
| PC | 6 | 64 program words per core |
| X, Y | 8 | scratch / loop counters |
| OSR + count | 8 + 4 | output shift register; count = bits remaining (0..8) |
| ISR + count | 8 + 4 | input shift register; count = bits collected (0..8) |
| TX FIFO | 4 x 8 | host -> core |
| RX FIFO | 4 x 8 | core -> host |
| pout / pdir | 8 + 8 | virtual pin port, mapped to pads by the crossbar |

Shared: 4 IRQ flags (inter-core sync), 16 physical inputs readable by every core.

## Encoding
`[15:12] op | [11:10] delay | [9:0] operand`. `delay` (0..3) = extra stall cycles *after* the instruction
(so total cycles = 1 + delay). Instruction effects occur on its first cycle.

| op | mnemonic | operand |
|---|---|---|
| 0 | `jmp [cond,] addr` | `[9:7]` cond, `[5:0]` addr |
| 1 | `wait pol pin\|irq N` | `[9]` 0=pin 1=irq, `[8]` polarity, `[3:0]` index |
| 2 | `delay N` | `[9:0]` N: instruction occupies exactly N cycles (N=0 treated as 1) |
| 3 | `set pins\|pindirs\|x\|y, imm` | `[9:8]` dest, `[7:0]` imm |
| 4 | `out dest, n` | `[9:7]` dest, `[3:0]` n (1..8) |
| 5 | `in src, n` | `[9:7]` src, `[3:0]` n (1..8) |
| 6 | `push [block]` / `pull [block]` | `[9]` 1=pull, `[8]` block |
| 7 | `mov dest, [!\|::]src` | `[9:7]` dest, `[6:5]` 0 none/1 invert/2 bit-reverse, `[4:2]` src |
| 8 | `add\|sub\|and\|or\|xor\|shl\|shr\|not x\|y [, imm5\|other]` | `[9]` dest y, `[8:6]` op, `[5]` imm, `[4:0]` imm |
| 9 | `ldi osr\|isr, imm` | `[8]` 0=osr 1=isr, `[7:0]` imm |
| 10 | `irq set\|clear N` | `[8]` 1=clear, `[1:0]` flag |
| 11 | `halt` | - |
| other | NOP | - |

`nop` assembles to `mov y, y`.

**jmp conditions:** always, `x--` (x!=0, then x-=1), `y--`, `x==y`, `pin` (jmp_pin high), `!pin`, `!osre` (OSR not empty), `x<y`.

**out dest:** pins, pindirs, x, y, null, pc, isr. **in src:** pins, x, y, null, osr. **mov dest:** pins, x, y, isr, osr, pc;
**mov src:** pins, x, y, null, isr, osr, status (`{tx_empty, rx_full}`).

Shift direction is set per core: `out_shl` (0 = LSB first, 1 = MSB first), `in_shl` likewise.
`autopull`: OUT refills OSR from the TX FIFO when empty (stalls if FIFO empty). `autopush`: IN pushes ISR to the
RX FIFO when 8 bits are collected (stalls if FIFO full). `wait 1 irq N` clears the flag when it passes.

## Per-core config word (4 host bytes)
```
byte0 = {0, out_base[2:0], out_cnt[3:0]}     byte1 = {0, set_base[2:0], set_cnt[3:0]}
byte2 = {in_base[3:0], jmp_pin[3:0]}         byte3 = {0000, autopush, autopull, in_shl, out_shl}
```
`set pins` writes `set_cnt` bits at `set_base`; `out pins, n` writes n bits at `out_base`; `mov pins` writes `out_cnt` bits at `out_base`.
`in pins` / `mov x, pins` read from physical input `in_base` upward.

## Timing rules (what makes it predictable)
1. A non-blocking instruction takes exactly `1 + delay` cycles; `delay N` takes exactly N.
2. Blocking instructions (`wait`, blocking push/pull, autopull/autopush stalls) take 1 cycle after the condition is met;
   the delay field then applies.
3. No pipeline hazards: every effect is visible to the next instruction.
