; UART transmitter, 8N1, 16 clocks per bit (adjust DELAYs for other baud rates).
; Host config: set_base=0,set_cnt=1,out_base=0 (pin bit0 = TX line). Push bytes to TX FIFO.
; cycles/bit = 16:  start = set(1)+delay(15);  data = out(1)+delay(14)+jmp(1);  stop = set(1)+delay(15)
.define BITDLY  14
start:
    set pins, 1           ; line idle high
    pull block            ; wait for a byte from the host
    set pins, 0           ; start bit
    delay 15
    set x, 7
bit:
    out pins, 1           ; LSB first
    delay BITDLY
    jmp x--, bit
    set pins, 1           ; stop bit
    delay 15
    jmp start
