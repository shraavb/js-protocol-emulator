# Evaluation rubric: PE-1 protocol emulator

Source of criteria: the Jane Street competition post and FAQ (blog.janestreet.com/protocol-emulator-asic-competition).
Jane Street states **no fixed weighting**. The weights below are my own, chosen to follow the order they give: flexibility
first, then protocols, uniqueness, design/verification method, with the write-up weighted heavily.

Section G (operability) is **not a stated Jane Street criterion**. It is an added lens: they name hardware debugging and
reverse engineering as the use case, and simple, deterministic, observable designs serve that. Keep it labelled as such in the write-up.

Score each item 0-3: 0 absent, 1 partial, 2 solid, 3 strong and evidenced. Every score needs a pointer to evidence
(a test, a log, a file). No evidence means a 0, whatever the intent.

## Gate: must pass before any scoring (pass/fail)
| Check | Evidence | Status |
|---|---|---|
| Tiny Tapeout flow produces GDS, precheck passes (KLayout DRC, LVS) | CI run link | not yet run (nothing pushed) |
| Tile size 8x4, CMOS5L / ttihp27a, 24 pins respected | `info.yaml` | check |
| Timing closes at the chosen clock (60 MHz demo board) | STA report, worst corner | local: +6.25 ns setup, +0.11 ns hold |
| SRAM macros powered and LVS clean (ExtendPowerStripes step, no LEF-only edits) | LVS and IR-drop reports | local: 0 LVS diffs; CI to confirm |
| Public repo with RTL, tests, ISA docs, assembler, examples, verification write-up | repo | in progress |
| Gate-level simulation (strongly recommended, treat as required) | GL test log | not started |

## A. Flexibility: can it run protocols it was not designed for? (weight 30)
| Item | 3 means | Evidence to produce |
|---|---|---|
| A1 Held-out protocol test | A protocol not in the design brief (1-Wire, PS/2, JTAG, WS2812, Manchester) written using only the assembler and a config change, no RTL edit | the program plus a passing test, with time spent |
| A2 Program capacity | Real protocols fit with headroom (I2C master/target use 61-62 of 64 words, so this is tight) | words used vs 64 per example |
| A3 Timing headroom | Minimum bit period per protocol is measured, not guessed | table: protocol, min period in clocks, max rate at 60 MHz |
| A4 Pin freedom | Any core can drive any pad, open-drain works, input sampling is predictable | crossbar test, I2C test |
| A5 Reprogram after reset | Program reload and run with no RTL change, via the host port only | `tools/pe_host.py` flow in a test |
| A6 Concurrency and roles | Several protocols at once, master and target roles | test with 3+ cores active |
| A7 Cycle-exact output | Pin edges land on the programmed clock, every run, including with other cores running and FIFOs stalling | test that counts clocks between edges, run with and without a busy neighbour core |
| A8 Input latency and sampling | Clocks from pad change to the program seeing it are fixed and documented (synchroniser depth included) | measured value in the ISA doc, used in the I2C and SPI target timing budget |
| A9 Timing resolution and jitter | Edge placement resolution (one clock = 16.7 ns at 60 MHz) is stated per protocol, with the rate limit it implies. Core-to-core skew is zero or documented | table: protocol, required tolerance, achieved error in ns |
| A10 Clock tolerance | States what clock accuracy each protocol needs. The demo board clock was measured at +92 ppm, and pads and mux add a few ns of jitter | note per protocol, with the external-oscillator option where it matters |

## B. Protocols demonstrated (weight 15)
| Item | 3 means |
|---|---|
| B1 UART | Common baud rates, TX and RX, tested against an independent model, framing error handled |
| B2 SPI | Modes 0-3, master and target, sclk rate range stated |
| B3 I2C | 100 and 400 kHz both tested (currently only SCL periods of 26 and 48 clocks), clock stretching status stated |
| B4 Stretch | At least one of low-speed USB or 10 Mbit Ethernet, with on-chip line coding or CRC (they favour more work on-chip) |
| B5 Honest limits | Every example lists what it does not do |

Fewer protocols with strong architecture and verification can win, so B4 is optional. Do not trade A or D for B4.

## C. Unique capability (weight 10)
| Item | 3 means |
|---|---|
| C1 Something the architecture enables that PIO or PRU do not, shown in a demo | a concrete example, not a claim |
| C2 Debug or trace features specific to hardware debugging and reverse engineering (their stated use) | usable on the demo board |
| C3 Novel verification or flow idea | described and reproducible |

## D. Verification (weight 20)
| Item | 3 means |
|---|---|
| D1 Directed tests per protocol | pass, and each test can fail (mutation check shown) |
| D2 Independent reference | at least one model or device not written by the same author as the program (the I2C and SPI models are self-written, so score this honestly) |
| D3 Differential ISA model | `tools/pe_sim.py` vs RTL on random programs (not yet written) |
| D4 Gate-level simulation | passes the same tests on the post-layout netlist |
| D5 Formal or constrained-random | even a small property set (FIFO never overflows, PC stays in range) |
| D6 FPGA run | optional. Not required by the competition, but useful evidence |
| D7 Reproducibility | one command runs everything, CI runs it |

## E. Write-up and toolchain (weight 15, they weight this heavily)
| Item | 3 means |
|---|---|
| E1 Readable README | a stranger can reproduce the result from it alone |
| E2 ISA doc matches RTL and assembler | checked by a test, not by eye |
| E3 Assembler | clear errors, labels, constants, listing output |
| E4 Examples | commented with cycle counts, each has a test |
| E5 Design rationale | explains why this architecture, with the alternatives rejected |
| E6 Results | area and timing as real numbers, with their limits stated |
| E7 AI disclosure | how AI tools were used, as they ask |

## F. Use of the area (weight 0 as a score, noted because they said they favour it)
They "favor designs that make the most of the area". Current: about 21% utilisation after the SRAM move. Either spend it on
capability (more cores, protocol helper units) or justify leaving it free. Record the decision in the write-up.

## G. Operability: simple, flexible, easy to debug (weight 10, added lens)
| Item | 3 means |
|---|---|
| G1 Determinism | one instruction per clock, no interrupts or caches, so any run is cycle-repeatable |
| G2 Small ISA | a person can hold it in their head. Count opcodes, and flag any that exist for one protocol only |
| G3 Observability | PC, stall reason, FIFO levels and halt state readable over the host port while running (check which exist today) |
| G4 Control | single-step, breakpoint or halt-on-condition (not in the current register map) |
| G5 Failure visibility | FIFO overflow and underflow, bad opcode and PC overrun are flagged, never silent |
| G6 Waveform clarity | signals named so a protocol program can be debugged in GTKWave with no RTL knowledge |
| G7 Toolchain debugging | assembler listing and a simulator trace with cycle numbers |

## Scoring sheet
| Section | Weight | Items scored | Raw (0-3 avg) | Weighted |
|---|---|---|---|---|
| A Flexibility | 30 | | | |
| B Protocols | 15 | | | |
| C Unique | 10 | | | |
| D Verification | 20 | | | |
| E Write-up | 15 | | | |
| G Operability | 10 | | | |
| Total | 100 | | | |

Weighted = (raw / 3) x weight. Any gate failure caps the entry as "not submittable", whatever the total.

## Known gaps today (from PLAN.md and the repo)
1. Gate not met: CI, precheck and gate-level sim have not run.
2. A1 and A3 have no evidence yet: no held-out protocol and no minimum-period table.
3. B3: I2C is tested only at two fast SCL periods, not at 100 and 400 kHz.
4. D2 and D3: the models are self-written and `tools/pe_sim.py` does not exist.
5. A7-A10, measured in `test/test.py` (`test_timing_*`, RTL sim only, gate-level not yet run):
   - A7 done: edges are exactly HI/LO clocks apart for five HI/LO pairs, and unchanged with UART and SPI cores running
     and the host hammering the register port. Limits found: one `delay` is at most 1023 clocks, and `delay 0` costs 1 clock.
   - A8 measured: pad change to a visible output change is 3 clocks (a `wait` plus `set` program, observed at the clock
     edges), the same for rising and falling. Not yet split into synchroniser depth vs instruction time. Record it in `docs/isa.md`.
   - A9 partly: two cores started by one CTRL write have 0 clocks of skew. Resolution is one clock. Not yet checked:
     jitter at the pads, which RTL sim cannot show.
   - A10 not started (a documentation task).
6. G3 and G4: confirm what the host registers expose. The register map has status, IRQ and FIFO flags but no PC readback or single-step.
