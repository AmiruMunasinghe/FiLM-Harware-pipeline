# tc-film-pipeline (PyTorch to Verilog FiLM Pipeline)

This repository contains an automated PyTorch-to-Verilog pipeline targeting Xilinx FPGAs to extract hardware metrics (Utilization, Fmax) for a FiLM (Feature-wise Linear Modulation) network layer.

## Features

- **PyTorch INT8 Quantization**: Quantizes the neural network weights and inputs to 8-bit integers for hardware deployment.
- **Automated Verilog RTL & Testbench Generation**: Exports hardware weights into `.hex` format and generates parameterized Verilog modules for MLP operations and systolic GEMM operations.
- **Vivado Out-Of-Context (OOC) Synthesis**: Runs automated TCL scripts inside Vivado to perform synthesis without physical I/O constraints to get accurate timing (WNS/Fmax) and resource utilization (LUTs, FF, BRAMs, DSPs).
- **Automated Timing Closure & Metrics Extraction**: Forces unconnected block design pins to external ports to bypass overly aggressive logic optimization sweeps (`opt_design`).

## Directory Structure

- `vivado_film/python/`: Contains Python model quantization, inference, intermediate tensor caching, and hardware weight `.hex` exporter scripts.
- `vivado_film/hdl/`: Contains the generated Verilog source code (e.g. `film_mlp.v`, `systolic_gemm_int8.v`) and testbenches.
- `vivado_film/run_synth_impl.tcl`: The primary TCL script that builds the Vivado project, constrains the clock at 100MHz, prevents logic sweeps, and generates the final hardware metrics.
- `vivado_film/sim/`: Vivado simulator scripts and batch files to verify functional correctness.

## Workflow

1. Train and prepare the neural network in PyTorch.
2. Run quantization scripts in `vivado_film/python/` to extract `int8` weights and scale factors.
3. Export golden vectors and hardware stimulus `hex` files to test the Verilog equivalents.
4. Execute `vivado -mode batch -source vivado_film/run_synth_impl.tcl` to generate the project, synthesize, setup timing constraints, and report final Fmax and resource usages.