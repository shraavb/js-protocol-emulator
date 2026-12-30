# Program the Arty over JTAG and load the ILA probe file.
#   vivado -mode batch -source fpga/program.tcl
set here [file dirname [file normalize [info script]]]
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a100t_0] 0]
current_hw_device $dev
set_property PROGRAM.FILE $here/build/arty_top.bit $dev
set_property PROBES.FILE  $here/build/arty_top.ltx $dev
set_property FULL_PROBES.FILE $here/build/arty_top.ltx $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "Programmed. ILAs: [get_hw_ilas]"
