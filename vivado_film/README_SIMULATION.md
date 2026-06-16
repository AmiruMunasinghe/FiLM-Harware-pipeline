# Stage 2B Deliverables: Simulation Readme & AXI Specs

## Overview
This hardware design realizes the promises made in our Stage 2A report (`TensorGate dvcon_software_stage.md`). 
Specifically:
1. **FiLM Reasoning** is kept in software (ARM PS) because it achieves `<1 ms` latency natively.
2. **MobileCLIP FastViT** depthwise and multi-head self-attention bottlenecks are hardware-accelerated.
3. This is achieved via our **Custom INT8 MAC Systolic Array** mapped securely into the FPGA Programmable Logic.

---

## Deliverable 3: AXI Interface Details
Our FastViT accelerator bypasses the CPU's DDR4 bandwidth wall by mapping INT8 network weights directly to **On-Chip Storage (BRAM)**.
- **AXI Controller:** Xilinx `axi_bram_ctrl` (AXI4-Lite standard mapped from PS to PL).
- **Base Address:** Assigned automatically by Vivado connection automation (`0x4000_0000`).
- **Data Width:** 32-bit transaction burst width.
- **Backing Storage:** `True Dual-Port BRAM` blocks feeding concurrently into the Systolic Array.

---

## Deliverables 2 & 5: Running the Testbench Simulation

This repository includes a `Makefile` to run the Vivado testbenches automatically.

### Prerequisites:
- `vivado` command line tools must be installed and in your PATH.
- `python` environment with `numpy`.

### Step 1: Generate FastViT Tensors
The Python script exports Golden INT8 vectors imitating a FastViT QKV matrix output.
```bash
make run_python_vectors
```

### Step 2: Execute Sim
```bash
make sim
```
Or execute Vivado's CLI manually:
```cmd
cd sim
vivado -mode batch -source xsim_run.tcl
```
The output logs will parse the pipelined latency and assert a `100% exact match` with golden PyTorch targets.