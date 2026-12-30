; SPI target for CPHA=1 (modes 1 and 3), MSB first, 8-bit frames.  The response bit changes on the leading edge;
; MOSI is sampled on the trailing edge.
; Virtual pin bit0 = MISO (map it to a bidirectional pad: it is released while CS_N is high).
; Host config: set_base=0, set_cnt=1, out_base=0, out_cnt=1, out_shl=1, in_shl=1, autopush=1, in_base=<MOSI index>.
; Mode: CPOL=0 -> ACT=1, IDL=0 (mode 1).  CPOL=1 -> ACT=0, IDL=1 (mode 3).  Override with the assembler's defines.
; Response bytes come from the TX FIFO (queue the NEXT frame's response early); empty FIFO sends DEFAULT.
; Limitations: as spi_slave_cpha0.asm.
.define SCK 3
.define CS  5
.define ACT 1
.define IDL 0
.define DEFAULT 0xFF
    set pindirs, 0
    set x, DEFAULT
    pull noblock
frame:
    wait 0 pin CS
    set pindirs, 1
bit:
    wait ACT pin SCK       ; leading edge: shift out
    out pins, 1
    wait IDL pin SCK       ; trailing edge: sample
    in pins, 1
    jmp !osre, bit
    wait 1 pin CS
    set pindirs, 0
    pull noblock
    jmp frame
