# Architecture (v0.1)

```
 host (RP2350 etc.) --SPI--> host_spi --> register file --> cfg / FIFOs / program memory
                                                   |
        pad inputs (16) ---------------------------+--> 4 x pe_core  --pout/pdir--> pin crossbar --> pads
```

* **Pads (TT demo board):** `ui[0..2]` host SCLK/MOSI/CS_N, `uo[0]` host MISO. Protocol inputs: `ui[7:3]` and `uio[7:0]`
  (physical input index 3..15; indices 0..2 see the host lines). Protocol outputs: `uo[7:1]` (push-pull) and `uio[7:0]`
  (output-enable follows the core's `pdir`, so I2C-style open-drain works).
* **Crossbar:** each of 16 output pads has a 6-bit entry `{en, core[1:0], bit[2:0]}` choosing which core's virtual
  port bit drives it. Any core can drive any pad.
* **Reset/run:** `CTRL = {hold[3:0], run[3:0]}`. Hold resets a core and its FIFOs; program memory survives.

## Host SPI protocol
SPI mode 0, sclk <= clk/4. Two bytes per transaction: `{rw, addr[6:0]}` then data (written, or returned on reads).

| addr | register |
|---|---|
| 0x00 | CTRL `{hold[3:0], run[3:0]}` |
| 0x01 | IRQ flags |
| 0x02 | IMEM address `{core[1:0], word[5:0]}` |
| 0x03 / 0x04 | IMEM data low / high (writing HIGH commits the word and auto-increments the address) |
| 0x08..0x17 | core config bytes: `0x08 + 4*core + byte` |
| 0x18..0x1B | TX FIFO push (core 0..3) |
| 0x1C..0x1F | RX FIFO pop (read) |
| 0x20..0x23 | status `{halted, rx_full, rx_empty, tx_full, tx_empty}` |
| 0x30..0x3F | pin crossbar entries (pad 0..15; pad 0 = host MISO, leave disabled) |
| 0x7E / 0x7F | ID (0x5E) / version |

Loading a program: hold core, set IMEM address, write LO/HI per word, write config, pin map, release hold, set run.
`tools/pe_host.py` generates exactly this sequence.

## Status of this design (v0.1)
* RTL simulates UART TX + UART RX + SPI master concurrently on three cores (loopback tests in `test/test.py`).
* Program memory is flip-flops for now; the plan is to move it to an IHP SRAM macro once area is measured.
