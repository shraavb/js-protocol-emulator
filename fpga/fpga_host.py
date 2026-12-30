#!/usr/bin/env python3
"""PC side of the Arty bridge: drive the emulator's SPI host port over the USB-UART.

    python3 fpga/fpga_host.py /dev/cu.usbserial-XXXX id
    python3 fpga/fpga_host.py /dev/cu.usbserial-XXXX blink 1000 1000        # core 0, pad 4 = JA[4]
    python3 fpga/fpga_host.py /dev/cu.usbserial-XXXX run examples/uart_tx.asm --core 0 --pad 4:0 --set 0,1 --out 0,1

Needs pyserial.  The Arty has two FTDI channels: use the second one (the UART), not the JTAG one.
"""
import argparse
import os
import sys

import serial

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import pe_host as H  # noqa: E402
from pe_asm import assemble  # noqa: E402

EX = os.path.join(os.path.dirname(__file__), "..", "examples")


class Bridge:
    def __init__(self, port, baud=1_000_000, timeout=1.0):
        self.s = serial.Serial(port, baud, timeout=timeout)
        self.s.reset_input_buffer()

    def play(self, trans):
        """Send every (wr, addr, data) transaction, return the reply byte of each."""
        out = bytearray()
        for wr, addr, data in trans:
            out += bytes([(wr << 7) | addr, data])
        self.s.write(out)
        got = self.s.read(len(trans))
        if len(got) != len(trans):
            raise IOError(f"bridge replied {len(got)} of {len(trans)} bytes: wrong port, board in reset, or no bitstream")
        return list(got)

    def write(self, addr, data):
        self.play([(1, addr, data)])

    def read(self, addr):
        return self.play([(0, addr, 0)])[0]


def run_program(b, core, words, cfg, pads):
    b.play([H.hold_cores(0xF)])
    b.play(H.load_core(core, words, cfg))
    b.play([H.pinmap(pad, c, bit) for pad, c, bit in pads])
    b.play([H.hold_cores(0x0), H.run_cores(1 << core)])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port")
    ap.add_argument("cmd", choices=["id", "blink", "run"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--baud", type=int, default=1_000_000)
    ap.add_argument("--core", type=int, default=0)
    ap.add_argument("--pad", default="4:0", help="pad:corebit, e.g. 4:0")
    ap.add_argument("--set", default="0,1", help="set_base,set_cnt")
    ap.add_argument("--out", default="0,1", help="out_base,out_cnt")
    a = ap.parse_args()
    b = Bridge(a.port, a.baud)
    if a.cmd == "id":
        v = b.read(H.REG_ID)
        print(f"ID = {v:#04x} ({'OK' if v == 0x5E else 'UNEXPECTED, expected 0x5e'})")
        return 0 if v == 0x5E else 1
    if a.cmd == "blink":
        hi, lo = (int(x) for x in a.args[:2]) if len(a.args) >= 2 else (1000, 1000)
        text = open(os.path.join(EX, "blink.asm")).read()
        words = assemble(text, defines={"HIDLY": hi - 1, "LODLY": lo - 2})
        pad, bit = (int(x) for x in a.pad.split(":"))
        run_program(b, a.core, words, H.cfg_word(set_base=0, set_cnt=1), [(pad, a.core, bit)])
        print(f"blinking {hi}/{lo} clocks on pad {pad} (JA[{pad}])")
        return 0
    path = a.args[0]
    sb, sc = (int(x) for x in a.set.split(","))
    ob, oc = (int(x) for x in a.out.split(","))
    pad, bit = (int(x) for x in a.pad.split(":"))
    run_program(b, a.core, assemble(open(path).read()), H.cfg_word(set_base=sb, set_cnt=sc, out_base=ob, out_cnt=oc),
                [(pad, a.core, bit)])
    print(f"running {path} on core {a.core}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
