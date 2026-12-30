# Arty A7-100T bring-up

Runs the emulator RTL on the Arty with a Vivado ILA on the pads. Proves function on real pins, not ASIC timing.

| File | Purpose |
|---|---|
| `arty_top.v` | Wrapper: 100 -> 60 MHz MMCM, BTN0 reset, pads on Pmods, LEDs, ILA probe nets |
| `sram_fpga.v` | Replaces the 4 IHP SRAM macros (same ports and read behaviour) |
| `uart_spi_bridge.v` | USB-UART -> chip's SPI host port (1 Mbaud, 2 bytes in, 1 byte out per transaction) |
| `arty.xdc` | Pins and constraints |
| `build.tcl` / `program.tcl` / `capture.tcl` | Build + insert ILA, program, arm and export VCD |
| `fpga_host.py` | PC side: `id`, `blink HI LO`, `run prog.asm` |
| `tb_bridge.v`, `run_tb.sh`, `gen_tx.py` | iverilog test of the bridge end to end (works without Vivado) |

## Pads
| Pmod | Signal |
|---|---|
| JA[7:0] | `uo_out[7:0]` (JA[0] is host MISO read-back; protocol outputs are JA[1..7]) |
| JB[4:0] | `ui_in[7:3]` protocol inputs |
| JC[7:0] | `uio[7:0]` bidirectional (I2C needs 4.7 kohm pull-ups to 3.3 V) |

Pmod pin order is 1,2,3,4,7,8,9,10 for index 0..7. LEDs: 0 clock locked, 1 heartbeat, 2 host bridge activity, 3 pad activity.

## Steps
1. `fpga/run_tb.sh` (no Vivado needed): must print PASS.
2. Check every `PACKAGE_PIN` in `arty.xdc` against Digilent's Arty A7 master XDC. They were written from memory.
3. `vivado -mode batch -source fpga/build.tcl` -> `fpga/build/arty_top.bit` and `.ltx`. Check `timing.rpt`.
4. `vivado -mode batch -source fpga/program.tcl` (USB cable in PROG/UART, JP1 on JTAG).
5. `python3 fpga/fpga_host.py /dev/cu.usbserial-XXXX id` -> `ID = 0x5e (OK)`. The Arty shows two serial ports; use the UART one (usually the higher-numbered).
6. `... blink 1000 1000` -> a 1000/1000 clock square wave on JA[4].
7. ILA: in Vivado Hardware Manager, or `capture.tcl -tclargs pad=uo_out[4] edge=R out=fpga/build/cap.vcd`, then start the program.

## Status: what has and has not been run
- Run: the bridge + chip in iverilog (ID read, program load, blink intervals exact at 1000/600 and 900/101); lint of `arty_top.v` against stub primitives.
- **Not run: any Vivado step.** `build.tcl`, `program.tcl`, `capture.tcl` and the XDC are untested. Likely first fixes: the ILA net names after synthesis, the best-effort PC probes (they print a message and are skipped if the names differ), and the `capture.tcl` trigger syntax.
- The FPGA has no extra input synchroniser, to match the ASIC RTL, so input timing below one clock is not meaningful on the FPGA.
- The ILA samples at 60 MHz: depth 8192 is about 0.14 ms.
