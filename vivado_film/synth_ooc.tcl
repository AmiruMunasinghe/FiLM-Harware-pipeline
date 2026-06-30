# synth_ooc.tcl
#----------------------------------------------------------------------------
# Non-project, out-of-context synth + place + route of the task-aware
# accelerator top (tc_accel_top) on the Kintex-7 XC7K325T-2.
#
# Produces utilisation and timing reports that demonstrate the architecture
# fits the device and closes timing.
#
# Run:  vivado -mode batch -source synth_ooc.tcl
#----------------------------------------------------------------------------

set part        "xc7k325tffg900-2"
set top         "tc_accel_top"
set rpt_dir     "./reports"

file mkdir $rpt_dir

# --- Read sources ---
read_verilog ./hdl/systolic_array_int8.v
read_verilog ./hdl/film_modulation_pow2.v
read_verilog ./hdl/bitonic_substage.v
read_verilog ./hdl/bitonic_sort16.v
read_verilog ./hdl/tc_accel_top.v
read_xdc     ./constraints/tc_accel.xdc

# --- Synthesis (out-of-context: no I/O buffers forced onto pads) ---
puts "================ SYNTHESIS ================"
synth_design -top $top -part $part -mode out_of_context -flatten_hierarchy rebuilt
report_utilization     -file $rpt_dir/post_synth_util.rpt
report_timing_summary  -file $rpt_dir/post_synth_timing.rpt

# --- Implementation ---
puts "================ IMPLEMENTATION ================"
opt_design
place_design
route_design

report_utilization        -file $rpt_dir/post_route_util.rpt
report_timing_summary      -file $rpt_dir/post_route_timing.rpt
report_drc                 -file $rpt_dir/post_route_drc.rpt

# --- Console summary of the headline numbers ---
puts "================ RESULT SUMMARY ================"
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts [format "Target period : 10.000 ns (100 MHz)"]
puts [format "WNS           : %s ns" $wns]
if {$wns ne ""} {
    set fmax [expr {1000.0 / (10.000 - $wns)}]
    puts [format "Achieved Fmax : %.1f MHz" $fmax]
}
puts "DSP/LUT/FF/BRAM utilisation written to $rpt_dir/post_route_util.rpt"
puts "==============================================="
