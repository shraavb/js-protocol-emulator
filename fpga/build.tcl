# Vivado batch build for the Arty A7-100T, with an ILA on the pads.
#   vivado -mode batch -source fpga/build.tcl [-tclargs depth=8192]
# Outputs in fpga/build/: arty_top.bit, arty_top.ltx (ILA probe names), timing and utilisation reports.
# NOT yet run: this was written without Vivado available. Expect to fix small Tcl/naming issues.

set here   [file dirname [file normalize [info script]]]
set src    [file normalize $here/../src]
set out    $here/build
set part   xc7a100tcsg324-1
set depth  8192
foreach a $argv { if {[regexp {^depth=(\d+)$} $a -> v]} { set depth $v } }
file mkdir $out

read_verilog [list $src/project.v $src/pe_core.v $src/fifo4.v $src/host_spi.v \
                   $here/sram_fpga.v $here/uart_spi_bridge.v $here/arty_top.v]
read_xdc $here/arty.xdc

synth_design -top arty_top -part $part
write_checkpoint -force $out/post_synth.dcp

# ---------------- ILA ----------------
proc bits {name n} {
    set nets {}
    for {set i 0} {$i < $n} {incr i} {
        set net [get_nets -quiet [format {%s[%d]} $name $i]]
        if {[llength $net] != 1} { error "ILA: net $name\[$i\] not found after synthesis (got '$net')" }
        lappend nets $net
    }
    return $nets
}
create_debug_core u_ila_0 ila
set_property C_DATA_DEPTH          $depth [get_debug_cores u_ila_0]
set_property C_TRIGIN_EN           false  [get_debug_cores u_ila_0]
set_property C_TRIGOUT_EN          false  [get_debug_cores u_ila_0]
set_property C_ADV_TRIGGER         false  [get_debug_cores u_ila_0]
set_property C_INPUT_PIPE_STAGES   0      [get_debug_cores u_ila_0]
set_property C_EN_STRG_QUAL        false  [get_debug_cores u_ila_0]
set_property ALL_PROBE_SAME_MU     true   [get_debug_cores u_ila_0]
set_property ALL_PROBE_SAME_MU_CNT 1      [get_debug_cores u_ila_0]
connect_debug_port u_ila_0/clk [get_nets clk60]

set_property port_width 40 [get_debug_ports u_ila_0/probe0]
connect_debug_port u_ila_0/probe0 [bits dbg_pads 40]
create_debug_port u_ila_0 probe
set_property port_width 8 [get_debug_ports u_ila_0/probe1]
connect_debug_port u_ila_0/probe1 [bits dbg_ctl 8]

# Optional: each core's program counter. Net names after synthesis vary, so this is best effort.
if {[catch {
    set pcs {}
    foreach c {0 1 2 3} {
        # Synthesis renames the flop output nets (pc_reg[0]_0, ...), so find the pc
        # flip-flop CELLS (names are stable) and take the net on each one's Q pin.
        set cells [lsort -dictionary [get_cells -hier -quiet -regexp ".*u_dut/g_core\\\[$c\\\]\\.u_core/pc_reg\\\[\\d+\\\]"]]
        if {[llength $cells] != 6} { error "core $c: found [llength $cells] pc flops" }
        foreach cell $cells {
            lappend pcs [get_nets -of_objects [get_pins $cell/Q]]
        }
    }
    create_debug_port u_ila_0 probe
    set_property port_width 24 [get_debug_ports u_ila_0/probe2]
    connect_debug_port u_ila_0/probe2 $pcs
    puts "ILA: added PC probes for 4 cores"
} msg]} { puts "ILA: no PC probes ($msg). Pads and control only." }

implement_debug_core
write_debug_probes -force $out/arty_top.ltx

# ---------------- implement ----------------
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp
report_timing_summary -file $out/timing.rpt
report_utilization    -file $out/utilization.rpt
report_clock_utilization -file $out/clocks.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "Setup WNS = $wns ns, hold WHS = $whs ns"
if {$wns < 0 || $whs < 0} { puts "WARNING: timing not met, see $out/timing.rpt" }

write_bitstream -force $out/arty_top.bit
puts "Wrote $out/arty_top.bit and $out/arty_top.ltx"
