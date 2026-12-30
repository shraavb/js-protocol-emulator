# Arm the ILA on a pad edge and save the capture as VCD (open it next to the cocotb tb.fst).
#   vivado -mode batch -source fpga/capture.tcl -tclargs pad=uo_out[4] edge=R out=fpga/build/cap.vcd
# Run program.tcl first and start your program from the host (fpga_host.py) once the ILA is armed:
# this script arms, waits up to `timeout` seconds, then uploads. Use hw_manager interactively if you
# prefer to start the program yourself after arming.
set here [file dirname [file normalize [info script]]]
set pad uo_out\[4\]; set edge R; set out $here/build/cap.vcd; set timeout 60; set pos 512
foreach a $argv {
    if {[regexp {^pad=(.+)$} $a -> v]}     { set pad $v }
    if {[regexp {^edge=(R|F|B)$} $a -> v]} { set edge $v }
    if {[regexp {^out=(.+)$} $a -> v]}     { set out $v }
    if {[regexp {^pos=(\d+)$} $a -> v]}    { set pos $v }
    if {[regexp {^timeout=(\d+)$} $a -> v]} { set timeout $v }
}
# dbg_pads layout: {ui_in[39:32], uio_in[31:24], uo_out[23:16], uio_out[15:8], uio_oe[7:0]}
set groups {ui_in 32 uio_in 24 uo_out 16 uio_out 8 uio_oe 0}
if {![regexp {^(\w+)\[(\d)\]$} $pad -> grp b]} { error "pad must look like uo_out\[4\]" }
set bit [expr {[dict get $groups $grp] + $b}]

open_hw_manager; connect_hw_server; open_hw_target
set ila [lindex [get_hw_ilas] 0]
set_property CONTROL.DATA_DEPTH [get_property CONTROL.DATA_DEPTH $ila] $ila
set_property CONTROL.TRIGGER_POSITION $pos $ila
# Match value: X everywhere except the chosen bit
set val [string repeat X 40]
set idx [expr {39 - $bit}]
set val [string replace $val $idx $idx [expr {$edge eq "B" ? "B" : $edge}]]
set probe [get_hw_probes dbg_pads -of_objects $ila]
set_property TRIGGER_COMPARE_VALUE "eq40'b$val" $probe
run_hw_ila $ila
puts "ILA armed on $pad ($edge). Start the program now."
wait_on_hw_ila -timeout $timeout $ila
display_hw_ila_data [upload_hw_ila_data $ila]
write_hw_ila_data -force -vcd_file $out [current_hw_ila_data $ila]
puts "Saved $out"
