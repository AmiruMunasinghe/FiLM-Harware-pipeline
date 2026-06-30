## tc_accel.xdc - timing constraint for OOC characterisation
## Target: Xilinx Kintex-7 XC7K325T-2 (Genesys-2)
##
## 100 MHz baseline target (10.0 ns). To find true Fmax, tighten the period
## (e.g. 4.0 ns) and re-run; achieved Fmax = 1 / (period - WNS).

create_clock -name clk -period 10.000 [get_ports clk]

## Relax I/O timing: this is an internal accelerator block characterised
## out-of-context, not pinned to physical pads.
set_input_delay  -clock clk 0.000 [all_inputs]
set_output_delay -clock clk 0.000 [all_outputs]
