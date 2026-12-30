#!/usr/bin/env python3
"""Write the UART byte stream that `fpga_host.py blink HI LO` would send, as hex, for tb_bridge.v."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import pe_host as H
from pe_asm import assemble

hi, lo = int(sys.argv[1]), int(sys.argv[2])
words = assemble(open(os.path.join(os.path.dirname(__file__), "..", "examples", "blink.asm")).read(),
                 defines={"HIDLY": hi - 1, "LODLY": lo - 2})
trans = ([(0, H.REG_ID, 0)]                                  # first: read the ID
         + [H.hold_cores(0xF)] + H.load_core(0, words, H.cfg_word(set_base=0, set_cnt=1))
         + [H.pinmap(4, 0, 0), H.hold_cores(0x0), H.run_cores(1)])
with open(sys.argv[3], "w") as f:
    for wr, addr, data in trans:
        f.write(f"{(wr << 7) | addr:02x}\n{data:02x}\n")
print(len(trans))
