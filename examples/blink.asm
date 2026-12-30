; Square wave on pin bit0 with exact periods (used by the timing tests).
; Host config: set_base=0,set_cnt=1.   Override HIDLY / LODLY with defines (the assembler has no expressions).
; high = set(1) + delay HIDLY                 = HIDLY+1 clocks
; low  = set(1) + delay LODLY + jmp(1)        = LODLY+2 clocks
; Defaults: 1000 clocks high, 1000 clocks low.
.define HIDLY 999
.define LODLY 998
top:
    set pins, 1
    delay HIDLY
    set pins, 0
    delay LODLY
    jmp top
