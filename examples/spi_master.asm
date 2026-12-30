; SPI master, any of the four modes, MSB first, 8 bits per frame, CS_N asserted for the frame.
; Virtual pins: bit0 = SCK, bit1 = CS_N, bit2 = MOSI.  MISO is read from physical input `in_base`.
; Host config: set_base=0, set_cnt=2 (SCK + CS_N), out_base=2, out_cnt=1 (MOSI), out_shl=1, in_shl=1, autopush=1.
; Push the byte to send into the TX FIFO; the byte read back appears in the RX FIFO.
;
; Mode select: override CPOL, P1, P2 and IDLEP with the assembler's defines (see tools/pe_spi.py), defaults are mode 0.
;   CPOL  SCK level while idle.
;   P1/P2 SCK level in the first / second half of each bit:  CPHA=0: P1=CPOL, P2=1-CPOL   CPHA=1: P1=1-CPOL, P2=CPOL.
;   IDLEP pins value while idle: CS_N high (bit1) and SCK at CPOL = 2 | CPOL.
;   mode 0: CPOL=0 P1=0 P2=1 IDLEP=2    mode 1: CPOL=0 P1=1 P2=0 IDLEP=2
;   mode 2: CPOL=1 P1=1 P2=0 IDLEP=3    mode 3: CPOL=1 P1=0 P2=1 IDLEP=3
; H = clocks per half-bit delay: one bit takes 2*H + 5 clocks.  SCK = clk / (2H+5), e.g. H=4 -> clk/13.
; MISO is sampled at the end of the second half, just before the slave's next shift edge.
.define CPOL  0
.define P1    0
.define P2    1
.define IDLEP 2
.define H     4
.define SETUP 8
idle:
    set pins, IDLEP        ; CS_N high, SCK idle
    pull block             ; next byte to send
    set pins, CPOL         ; assert CS_N (SCK stays idle)
    delay SETUP            ; CS setup time
bit:
    set pins, P1           ; first half: for CPHA=0 this is the trailing edge of the previous bit
    out pins, 1            ; MOSI = next bit, changes just after the edge
    delay H
    set pins, P2           ; second half: for CPHA=0 this is the leading edge
    delay H
    in pins, 1             ; sample MISO (autopush after 8 bits)
    jmp !osre, bit
    set pins, CPOL         ; return SCK to idle (the last trailing edge in CPHA=0)
    delay SETUP            ; CS hold time
    jmp idle
