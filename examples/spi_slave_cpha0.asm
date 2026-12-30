; SPI target for CPHA=0 (modes 0 and 2), MSB first, 8-bit frames.  The first response bit is driven as soon as
; CS_N falls; later bits change after each trailing edge; MOSI is sampled on the leading edge.
; Virtual pin bit0 = MISO (map it to a bidirectional pad: it is released while CS_N is high).
; Physical inputs: SCK, MOSI (read with `in pins`, so in_base = MOSI index), CS_N.
; Host config: set_base=0, set_cnt=1 (pindirs of MISO), out_base=0, out_cnt=1, out_shl=1, in_shl=1, autopush=1, in_base=<MOSI>.
; Mode: CPOL=0 -> ACT=1, IDL=0 (mode 0).  CPOL=1 -> ACT=0, IDL=1 (mode 2).  Override with the assembler's defines.
; Response bytes come from the TX FIFO (queue the NEXT frame's response early: it is fetched when the previous frame ends);
; if the FIFO is empty the byte DEFAULT is sent.  Received bytes go to the RX FIFO.
; Limitations: frames must be whole bytes (an aborted frame leaves the target waiting for clocks: reset the core);
; SCK must be at least 4 clk cycles per half period.
.define SCK 3
.define CS  5
.define ACT 1
.define IDL 0
.define DEFAULT 0xFF
    set pindirs, 0
    set x, DEFAULT
    pull noblock           ; first response byte
frame:
    wait 0 pin CS          ; frame starts
    set pindirs, 1         ; drive MISO
bit:
    out pins, 1            ; MISO = next response bit
    wait ACT pin SCK       ; leading edge
    in pins, 1             ; sample MOSI (autopush after 8 bits)
    wait IDL pin SCK       ; trailing edge
    jmp !osre, bit
    wait 1 pin CS          ; frame ends
    set pindirs, 0         ; release MISO
    pull noblock           ; response for the next frame
    jmp frame
