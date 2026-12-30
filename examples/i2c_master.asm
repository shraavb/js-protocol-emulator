; I2C master: writes, reads and repeated START, driven by a command stream in the TX FIFO. Open-drain.
; Virtual pins: bit0 = SCL, bit1 = SDA.  Both are driven by DIRECTION only: pout stays 0, pdir bit = 1 pulls the
; line low, pdir bit = 0 releases it (external pull-up makes it high).  Map both to bidirectional pads.
; Host config: set_base=0, set_cnt=2, out_base=0, out_shl=1, in_shl=1, autopush=1, in_base=<physical index of the SDA pad>.
;
; Command byte (TX FIFO), top 2 bits = operation:
;   0x00  START (also repeated START)
;   0x40  WRITE: the next FIFO byte is sent MSB first; one status byte goes to the RX FIFO afterwards (0 = ACK, 1 = NACK)
;   0xBB  READ one byte and ACK it       0x91  READ one byte and NACK it (use for the last byte)
;         A read byte goes to the RX FIFO.  Bits 5:0 of a READ command are the pin-direction patterns used for the
;         ACK bit (SCL low, SCL high, SCL low), two bits each, so the ACK level comes from the command itself.
;   0xC0  STOP
; Example register read: START, WRITE a<<1, WRITE reg, START, WRITE a<<1|1, READ(0xBB)..., READ(0x91), STOP.
; Limitation: no clock stretching (SCL is never read).
; Timing: Q = clocks per quarter bit; SCL period is about 4*Q.  Q=150 gives ~100 kHz at 60 MHz, Q=38 gives ~400 kHz.
.define Q 6
    set pins, 0b00
    set pindirs, 0b00      ; release both lines
cmd:
    pull block
    out x, 2               ; operation; the other 6 bits stay in the OSR
    jmp x--, n1
start:                     ; operation 0: START / repeated START
    set pindirs, 0b01      ; SCL low, SDA released
    delay Q
    set pindirs, 0b00      ; SCL high
    delay Q
    set pindirs, 0b10      ; SDA low: the START condition
    delay Q
    set pindirs, 0b11      ; SCL low
    jmp cmd
n1:
    jmp x--, n2
write:                     ; operation 1: send the next FIFO byte
    pull block
wbit:
    out x, 1               ; next bit, MSB first
    jmp x--, wone
    set pindirs, 0b11      ; 0: pull SDA low (SCL already low)
    delay Q
    set pindirs, 0b10      ; SCL released = high
    delay Q
    set pindirs, 0b11      ; SCL low
    jmp wmore
wone:
    set pindirs, 0b01      ; 1: release SDA
    delay Q
    set pindirs, 0b00      ; SCL high
    delay Q
    set pindirs, 0b01      ; SCL low
wmore:
    jmp !osre, wbit
    set pindirs, 0b01      ; ACK clock: release SDA, SCL low
    delay Q
    set pindirs, 0b00      ; SCL high
    delay Q
    in pins, 1             ; SDA: 0 = ACK, 1 = NACK
    push                   ; report it
    set pindirs, 0b01      ; SCL low
    delay Q
    jmp cmd
n2:
    jmp x--, stop
read:                      ; operation 2: receive one byte, then send the ACK bit
    set y, 7
rbit:
    set pindirs, 0b01      ; SCL low, SDA released
    delay Q
    set pindirs, 0b00      ; SCL high
    delay Q
    in pins, 1             ; sample SDA (autopush after 8 bits)
    set pindirs, 0b01      ; SCL low
    jmp y--, rbit
    out pindirs, 2         ; ACK bit, SCL low   (patterns come from the command byte)
    delay Q
    out pindirs, 2         ; ACK bit, SCL high
    delay Q
    out pindirs, 2         ; ACK bit, SCL low
    delay Q
    jmp cmd
stop:                      ; operation 3: STOP
    set pindirs, 0b11      ; SDA low, SCL low
    delay Q
    set pindirs, 0b10      ; SCL high
    delay Q
    set pindirs, 0b00      ; SDA high: the STOP condition
    delay Q
    jmp cmd
