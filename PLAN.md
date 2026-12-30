# Plan: PE-1 protocol emulator for the Jane Street ASIC competition

Deadline: **11:59pm AoE, Mon 18 Jan 2027** (plan written 27 Dec 2026, so ~22 days).
Target: IHP 130nm CMOS5L via Tiny Tapeout, 8x4 tiles (~1.2 mm² die), 24 pins, ~60 MHz clock.
Repo: `shraavb/js-protocol-emulator` (fork of `ttihp-verilog-template`).

## 1. Goal and what gets judged
Judges weigh **flexibility** (can it be reprogrammed for protocols it wasn't designed for), then protocols
demonstrated, anything unique, and how it was designed and verified. The write-up is weighted heavily, and fewer
protocols with strong architecture and verification can win. So the plan optimises for: a clean general
architecture, a real toolchain, honest verification, and a clear write-up. Not for the longest protocol list.

Required: UART, SPI, I2C (standard rates; concurrent protocols and controller/target roles are a plus).
Stretch: low-speed USB, 10 Mbit Ethernet, then JTAG/SWD/PS2/CAN.

## 2. Architecture decision (already made)
A cluster of 4 deterministic PE-1 cores (PIO/PRU style): 16-bit ISA, 1 instruction per clock, no interrupts, hardware
shift registers + FIFOs, cycle-exact delays, small ALU, shared pin crossbar, SPI host/program-load port.
Rationale: protocol emulation needs exact pin timing, which plain CPUs and GPUs give up; an eFPGA doesn't fit.
See `docs/isa.md`, `docs/architecture.md`.

## 3. Current status (v0.1, 27 Dec)
| Item | State |
|---|---|
| ISA + assembler (`tools/pe_asm.py`) | done, covers all opcodes |
| RTL: core, FIFO, host SPI, crossbar | done |
| Sim: UART TX/RX loopback + SPI master, 3 cores concurrent | passing (`make -C test`) |
| Hardening (yosys+OpenROAD, CMOS5L, 8x4) | routed clean, 59% util, meets 60 MHz (section 4); DRC/LVS/precheck pending |
| I2C, USB, Ethernet, target-mode SPI/I2C | not started |
| Gate-level sim, precheck, write-up | not started |

## 4. First hardening results and what they imply
First full local run (yosys + OpenROAD via LibreLane, IHP CMOS5L, 8x4 die, 20 ns config clock), design v0.1:

| Metric | Result |
|---|---|
| Die area | 1,225,260 um^2 (1.23 mm^2) |
| Std-cell instances | 43,573 |
| Std-cell area | 716,287 um^2 (**59.3% utilisation**) |
| Synthesis-only area | ~600K um^2 (placement/CTS/resizing added ~19%) |
| Detailed routing | **0 DRC violations** (converged in 5 iterations) |
| Setup slack (nominal corner, mid-PnR STA) | **+11.6 ns** at a 20 ns period, so the critical path is ~8.4 ns and **60 MHz (16.7 ns) closes** |
| Hold slack | +0.29 ns |
| Not yet checked | Magic DRC, LVS, KLayout DRC, IR drop, TT precheck, gate-level sim |

Reading: the design **fits and meets timing at 60 MHz**, but it already uses ~60% of the die, almost all of it the
flip-flop program memory (4 cores x 64 words x 16 bits ~ 4K flops plus 64:1 read muxes). Moving it to an SRAM macro
should free a large fraction of that area and leave room for the protocol helper units (bit-stuff/NRZI, CRC) and
a 4th/5th core if useful. Timing is not the problem, so the registered-fetch change in A.2 becomes optional and
should be made only if the SRAM macro requires a registered read.

Caveat: these are numbers from the local flow at the nominal corner; the final authority is the GitHub Actions run
(gds + precheck + gl_test), which has not been run yet because nothing has been pushed.

## 4b. SRAM program memory (v0.2, 27 Dec)

Each core's program memory is now an `RM_IHPSG13_1P_64x16_c2` macro (4 macros, 60,962 um2 total). Fetch addresses the macro with the combinational next PC, so a core still executes one instruction per clock. Both cocotb tests pass unchanged. Hardened with LibreLane 3.1.0.dev4 (the version Tiny Tapeout CI uses), full log in `docs/harden_v0.2_sram.log`.

| | v0.1 (flops) | v0.2 (SRAM) |
|---|---|---|
| Std-cell area (no fill, no macros) | 716,801 um2 | about 190,000 um2 |
| Macro area | 0 | 60,962 um2 |
| Die | 1,225,260 um2 | 1,225,260 um2 |
| Utilization (instances excl. fill) | 59.3% | 20.8% |
| Setup WS, worst corner (final) | +3.76 ns | +6.25 ns |
| Hold WS (final) | +0.10 ns | +0.11 ns |
| Route DRC / LVS differences | 0 / 0 | 0 / 0 |

Std-cell area is derived (total instance area minus fill minus macros), not read from one metric. Both columns are final-run, worst-corner figures from the same toolchain family, so they are comparable. Not yet run: KLayout and Magic DRC (disabled in config as the SRAM example does), TT precheck, gate-level simulation, CI. Nothing is pushed.

Local tool note: the venv must use `librelane==3.1.0.dev4`. Version 3.1.1 makes the IR-drop step fatal on the SRAM macro power check (`PSM-0069`), which CI tolerates.

## 4c. I2C master (read/write/repeated START) and target (28 Dec)

- `examples/i2c_master.asm` (61 of 64 words): command-stream master. START / WRITE / READ-with-ACK / READ-with-NACK / STOP bytes go through the TX FIFO, so any sequence including repeated START and register reads is expressible. The ACK-bit pin patterns travel inside the READ command byte, which is what made it fit.
- `examples/i2c_target.asm` (62 of 64 words): target at a compile-time address. ACKs its address, pushes written bytes to the RX FIFO, serves reads from the TX FIFO, handles repeated START and STOP by watching SDA while SCL is high.
- Tests (cocotb, RTL sim, all passing): master write incl. a NACK on a wrong address, master read, register read with repeated START (against a Python target model); target write, ignored foreign address, read, write-then-repeated-START-read (against a Python master model).
- Honest limits: both models were written by me, so this shows the programs match my reading of the protocol, not an independent reference. Tested only at SCL periods of 26 and 48 clocks (about 2.3 and 1.25 MHz at 60 MHz), not at 100/400 kHz. No clock stretching in either program, no 10-bit addressing, no general call, no multi-master arbitration. The target's polling loop is the tightest timing: see the minimum SCL period before claiming a speed.

## 4d. SPI modes 0-3, master and target (28 Dec)

- `examples/spi_master.asm` (14 words): one program for all four modes. The mode is chosen with assembler defines (`CPOL`, `P1`, `P2`, `IDLEP`; helper `tools/pe_spi.py`, new `assemble(..., defines=...)` option, like `-D`). One bit takes 2*H+5 clocks.
- `examples/spi_slave_cpha0.asm` (modes 0, 2) and `spi_slave_cpha1.asm` (modes 1, 3), 14 words each, CPOL set by defines. MISO is released while CS_N is high. Response bytes come from the TX FIFO, with a default byte if none is queued.
- Tests (cocotb, RTL sim, all passing): master in all four modes against a mode-aware Python target (3 frames each, checks data both ways, SCK idle level at CS assert/release, exactly 8 sample edges per frame); target in all four modes against a mode-aware Python master (3 frames each, checks MISO is released/driven with CS_N). Both were checked to FAIL when the program is built for the wrong mode.
- Findings worth putting in the write-up: an unmapped pad outputs 0, so CS_N reads low until the pad is mapped. Start the core first (it parks at `pull block` with CS_N high), map the pads after, and put a pull-up on CS_N on the board.
- Limits: frames are 8 bits only; the target needs at least 4 clocks per SCK half period and an aborted frame leaves it waiting (reset the core); the target's response byte is fetched at the end of the previous frame, so it lags by one frame; tested at 2*H+5 = 13 clocks/bit (master) and 16 clocks/half period (target model), not at the fastest rates.

## 5. Work plan
### Phase A, area and timing closure (27 Dec - 31 Dec)
1. **Program memory to SRAM macro.** Flip-flop program memory (~4K flops) dominates area. Move to an IHP SRAM macro
   (see Ken Pettit's walkthrough and TT's `ttihp-cmos5l-sram-example`; needs the `ExtendPowerStripes` step).
   Decision point: one shared SRAM with a 4-way round-robin fetch, or per-core small SRAMs. Prefer one macro,
   fetch pipelined by one stage, because a registered fetch also fixes the program-memory timing path.
   Note a registered fetch changes jump timing (1 extra cycle on taken jumps). Document it in the ISA and rebalance
   example delays, or add a one-instruction prefetch with next-PC speculation to keep jumps free.
2. **Critical path** (PC -> imem read mux -> decode -> ALU/pin write) already meets 60 MHz with ~11 ns spare in the
   local run, so no timing rework is needed unless the SRAM macro forces a registered read.
3. **Re-harden and record area per block** (core, FIFOs, host, crossbar) in a table.
4. Exit criterion: hardens with no DRC/LVS/precheck errors, setup/hold clean at 60 MHz, utilisation <= ~70%.

### Phase B, protocols (1 Jan - 8 Jan)
Each protocol gets: assembly program, cocotb test against a behavioural model, a timing check, and a doc page.
1. **I2C controller** (open-drain, 100/400 kHz, START/STOP/ACK/clock-stretch via `wait pin`). Needs `pdir` open-drain
   (already supported) and a read path. Verify against an I2C slave model in the testbench.
2. **I2C target** (address match + ACK + data), proving controller/target role flexibility on the same hardware.
3. **SPI modes 0-3, controller and target** (extend current mode-0 master; add CS-framed target using `wait pin`).
4. **UART baud sweep + parity/2 stop bits**, using config instead of new hardware.
5. **Concurrency demo:** UART + SPI + I2C simultaneously on separate cores sharing pads via the crossbar.
6. **Stretch (only if A and the above are green by 5 Jan):**
   * Low-speed USB TX/RX: needs NRZI + bit-stuffing + CRC16. Add a small hardware helper (bit-stuff/NRZI unit)
     shared by cores; start with a TX-only SOF/token demonstration.
   * 10BASE-T: Manchester at 20 MHz half-bit rate is only 3 clocks per half bit at 60 MHz. Likely TX-only with a
     preamble + frame + CRC32 helper; RX needs oversampling clock recovery, so mark as stretch/optional.
   * JTAG/SWD bit-bang as cheap additional flexibility evidence.

### Phase C, verification (6 Jan - 14 Jan)
* cocotb regression for every protocol, run in CI (`test.yaml`).
* Python ISA reference model (`tools/pe_sim.py`) cross-checked against RTL on random programs (differential test):
  the strongest "how it was verified" story for the write-up.
* Assembler tests (encode/decode round trip, error cases).
* **Gate-level simulation** of the hardened netlist with the same cocotb tests (`make GATES=yes`).
* Optional: formal checks on FIFOs and the host SPI protocol with SymbiYosys.
* FPGA bring-up on the Arty A7-100T (or PYNQ-Z2): same RTL, real UART/SPI/I2C devices on Pmod pins, logic-analyzer
  captures for the write-up.

### Phase D, packaging (14 Jan - 18 Jan)
* README + architecture write-up: motivation, ISA, timing model, design decisions and the trade-offs not taken
  (CPU, GPU, eFPGA), area/timing tables, verification summary, AI-tool disclosure (required).
* Toolchain: assembler, loader script for the RP2350 (MicroPython SPI), example programs, docs on adding a protocol.
* Final GitHub Actions run green (gds + precheck + gl_test), tag a release, submit the repo link via the form
  (sent by email to sign-up recipients; check `asic-competition@janestreet.com` if not received).
* Buffer: 16-18 Jan reserved for fixes only.

## 6. Risks and mitigations
| Risk | Mitigation |
|---|---|
| Timing does not close at 60 MHz | registered fetch; lower clock (competition allows any frequency); simplify ALU |
| SRAM macro integration/DRC/power-stripe problems | follow TT's SRAM example exactly; fallback = shrink to flop imem with fewer words |
| Area overrun | per-block area table early; cut to 2-3 cores or 32 words/core |
| I2C/USB timing corner cases | protocol models + logic analyzer on FPGA; keep stretch goals optional |
| Local flow differs from CI | rely on the official GitHub Action as the source of truth for the final run |
| Time | strict phase gates; write-up starts by 10 Jan regardless of stretch status |

## 7. Immediate next steps
1. Read the hardening reports and fill section 4.
2. Implement the SRAM + registered-fetch change (Phase A.1/A.2) on a branch, re-harden.
3. Start the I2C controller program and slave model in parallel with Phase A.
