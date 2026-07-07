# Out-of-context synthesis of accelerator_top for the Genesys-2 (Kintex-7 325T)
# Produces real LUT / DSP / BRAM / timing numbers for the Stage 2B report.
#
# Usage:  vivado -mode batch -source run_synth_ooc.tcl
# Run from the vivado_film/ directory.

# Genesys-2 carries an xc7k325tffg900-2; that device's support files are not
# installed in this Vivado, so synthesize for the closest installed Kintex-7
# (same fabric primitives — LUT6/DSP48E1/BRAM36 — so utilization carries over).
set PART xc7k160tffg676-2
set RTL_DIR  ../rtl
set HW_DIR   python/film_hw
set OUT_DIR  synth_ooc

file mkdir $OUT_DIR

create_project -in_memory -part $PART

read_verilog [list \
    $RTL_DIR/register_file.v \
    $RTL_DIR/controller_fsm.v \
    $RTL_DIR/compute_engine.v \
    $RTL_DIR/film_requant.v \
    $RTL_DIR/film_mac_array.v \
    $RTL_DIR/bitonic_sorter16.v \
    $RTL_DIR/film_dma_fetch.v \
    $RTL_DIR/film_engine.v \
    $RTL_DIR/axi_slave.v \
    $RTL_DIR/axi_master.v \
    $RTL_DIR/dma_read_engine.v \
    $RTL_DIR/dma_write_engine.v \
    $RTL_DIR/accelerator_top.v \
]

set_property include_dirs $HW_DIR [current_fileset]

# 50 MHz target clock (VEGA SoC)
set clk_constraint "create_clock -period 20.000 -name clk \[get_ports clk\]"
set f [open $OUT_DIR/ooc.xdc w]
puts $f $clk_constraint
close $f
read_xdc -mode out_of_context $OUT_DIR/ooc.xdc

synth_design -top accelerator_top -part $PART -mode out_of_context \
    -generic WROM_FILE=$HW_DIR/weights_rom.hex \
    -generic RQROM_FILE=$HW_DIR/requant_rom.hex \
    -generic TEMB_FILE=$HW_DIR/text_emb_rom.hex

report_utilization -file $OUT_DIR/utilization.rpt
report_utilization -hierarchical -file $OUT_DIR/utilization_hier.rpt
report_timing_summary -file $OUT_DIR/timing.rpt
report_power -file $OUT_DIR/power.rpt

puts "OOC synthesis complete. Reports in $OUT_DIR/"
