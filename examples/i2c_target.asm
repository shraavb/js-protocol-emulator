; I2C target (slave) at a fixed 7-bit address: ACKs its address, receives write data into the RX FIFO and
; serves read data from the TX FIFO.  Open-drain: only SDA is driven.  The address is a compile-time constant
; (change ADDR and reassemble), which is the point of a reprogrammable chip.
; Virtual pin bit0 = SDA (map it to a bidirectional pad).  SCL is a plain physical input.
; Host config: set_base=0, set_cnt=1, out_base=0, out_cnt=1, in_shl=1, in_base=<SDA index>, jmp_pin=<SCL index>
; (no autopull, no autopush).  Physical pin numbers are the .define values below.
; Read data must be in the TX FIFO before the master reads (no clock stretching).  Handles repeated START and STOP.
; Limitations: no clock stretching, no general call, address byte is not forwarded to the host.
.define SCL 8
.define SDA 9
.define ADDR 0x50
    set pins, 0
    set pindirs, 0             ; release SDA
wstart:                        ; START = SDA falls while SCL is high
    wait 1 pin SDA
    wait 1 pin SCL
    wait 0 pin SDA
    jmp pin, hdr               ; SCL still high: it was a START
    jmp wstart
hdr:                           ; receive the address byte
    mov isr, null
    ldi osr, 0                 ; OSR count (8) is the bit counter
abit:
    wait 0 pin SCL
    wait 1 pin SCL
    in pins, 1
    out null, 1
    jmp !osre, abit
    mov x, isr
    shr x                      ; 7-bit address (shift right by one)
    set y, ADDR
    jmp x==y, matched
    jmp wstart                 ; not for us: stay silent until the next START
matched:
    wait 0 pin SCL
    set pindirs, 1             ; ACK: pull SDA low
    wait 1 pin SCL
    wait 0 pin SCL
    set pindirs, 0
    mov x, isr
    and x, 1                   ; R/W bit
    jmp x--, txbyte            ; 1 = master reads
rxbyte:                        ; master writes
    mov isr, null
    ldi osr, 0
rbit:
    wait 0 pin SCL
    wait 1 pin SCL             ; SCL rising: SDA is valid
    in pins, 1
    mov x, pins
    and x, 1                   ; x = the bit just sampled
hold:
    jmp !pin, nextbit          ; SCL fell: normal data bit
    mov y, pins
    and y, 1
    jmp x==y, hold             ; SDA steady
    jmp x--, hdr               ; SDA fell with SCL high: repeated START
    jmp wstart                 ; SDA rose with SCL high: STOP
nextbit:
    out null, 1
    jmp !osre, rbit
    push                       ; byte to the RX FIFO
    wait 0 pin SCL
    set pindirs, 1             ; ACK
    wait 1 pin SCL
    wait 0 pin SCL
    set pindirs, 0
    jmp rxbyte
txbyte:                        ; master reads
    pull block
    mov osr, !osr              ; SDA is driven low for a 0 bit, so invert: pdir = NOT data
tbit:
    wait 0 pin SCL
    out pindirs, 1
    wait 1 pin SCL
    jmp !osre, tbit
    wait 0 pin SCL
    set pindirs, 0             ; release SDA for the master's ACK/NACK
    wait 1 pin SCL
    mov x, pins
    and x, 1                   ; 0 = ACK (more), 1 = NACK (done)
    jmp x--, wstart
    jmp txbyte
