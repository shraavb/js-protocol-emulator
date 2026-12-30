; UART receiver, 8N1, 16 clocks per bit. RX line on physical input pin 5 (change in_base and wait idx together).
; Host config: in_base=5, in_shl=0 (LSB first), autopush=1. Received bytes appear in the RX FIFO.
start:
    wait 0 pin 5           ; falling edge of the start bit
    delay 22               ; land in the middle of data bit 0
    set x, 7
bit:
    in pins, 1             ; sample one bit (autopush when 8 collected)
    delay 14               ; 1 + 14 + 1 (jmp) = 16 clocks per bit
    jmp x--, bit
    wait 1 pin 5           ; wait for the stop bit before re-arming
    jmp start
