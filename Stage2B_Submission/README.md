# Stage 2B Submission — MobileCLIP FastViT Hardware Accelerator for VEGA SoC

DVCon India 2026 Hardware Design Contest
Target Platform: VEGA SoC (AS1061 — RISC-V RV64GC, 50 MHz, AXI4 64-bit)

---

## Deliverable Checklist

| # | Deliverable                  | Location                                                                 |
|---|-------------------------------|---------------------------------------------------------------------------|
| 1 | Working design (RTL Code)     | [`rtl/`](rtl/) — 8 Verilog modules                                       |
| 2 | Testbench                     | [`tb/accelerator_tb.sv`](tb/accelerator_tb.sv)                           |
| 3 | AXI interface details         | [`docs/axi_interface.md`](docs/axi_interface.md)                         |
| 4 | Makefile (Vivado / Questa)    | [`scripts/Makefile.vivado`](scripts/Makefile.vivado), [`scripts/Makefile.questa`](scripts/Makefile.questa) |
| 5 | README to run the simulation  | This file (see **Running the Simulation** below)                        |
| 6 | Report                        | [`docs/report.md`](docs/report.md) — includes all sections (a)-(f) below |

### Report sections (Deliverable 6)

| Section | Content | Location in report.md |
|---|---|---|
| 6a | Block diagram of the design | Section 1 — embedded [`block_diagram.svg`](docs/block_diagram.svg) |
| 6b | Simulation setup block diagram | Section 2 — embedded [`simulation_setup.svg`](docs/simulation_setup.svg) |
| 6c | Summary of RTL | Section 3 — per-module purpose/interfaces/function |
| 6d | Simulation results | Section 4 — verified transaction timeline, output values, console summary |
| 6e | Current status | Section 5 — completed/verified/remaining |
| 6f | Acceleration achieved | Section 6 — measured hardware latency + estimated CPU baseline comparison |

---

## Directory Structure

```
Stage2B_Submission/
├── rtl/                              RTL source (8 modules)
│   ├── accelerator_top.v             Top-level integration
│   ├── axi_slave.v                   AXI4 slave (CPU config interface, base 0x20060000)
│   ├── axi_master.v                  AXI4 master (DDR3 DMA, base 0x80000000)
│   ├── register_file.v               Memory-mapped control/status/address registers
│   ├── controller_fsm.v              6-state sequencing FSM
│   ├── compute_engine.v              8x INT8 MAC with saturation
│   ├── dma_read_engine.v             Buffers DDR3 burst reads (Input A, Input B)
│   └── dma_write_engine.v            Buffers and bursts results to DDR3
├── tb/
│   └── accelerator_tb.sv             SystemVerilog testbench (CPU BFM + DDR3 model)
├── docs/
│   ├── report.md                     Full technical report (sections a-f)
│   ├── axi_interface.md              AXI4 Slave/Master signal tables, timing, register map
│   ├── block_diagram.svg             Hardware block diagram (vector graphic)
│   ├── simulation_setup.svg          Simulation setup block diagram (vector graphic)
│   └── simulation_evidence/
│       └── simulation.log            Actual Vivado xsim console log from a passing run
├── scripts/
│   ├── Makefile.vivado               compile / simulate / wave / clean (xvlog/xelab/xsim)
│   └── Makefile.questa               compile / simulate / wave / clean (vlog/vsim)
└── README.md                         This file
```

---

## VEGA SoC Architecture

| Parameter         | Value           |
|--------------------|-----------------|
| Processor          | AS1061          |
| ISA                 | RISC-V RV64GC   |
| Clock Frequency     | 50 MHz          |
| Bus Protocol        | AXI4            |
| Data Bus Width      | 64-bit          |
| Address Bus Width   | 64-bit          |
| AXI ID Width        | 12-bit          |

## Register Map (base `0x20060000`)

| Offset | Register              | Description                                  |
|--------|------------------------|-----------------------------------------------|
| 0x00   | Control/Status         | [0]=Start(W), [1]=Busy(R), [2]=Done(R, sticky) |
| 0x10   | Input A Address LSB    | DDR3 source address for input A (lower 32b)   |
| 0x14   | Input A Address MSB    | DDR3 source address for input A (upper 32b)   |
| 0x1C   | Input B Address LSB    | DDR3 source address for input B (lower 32b)   |
| 0x20   | Input B Address MSB    | DDR3 source address for input B (upper 32b)   |
| 0x28   | Output Address LSB     | DDR3 destination address (lower 32b)          |
| 0x2C   | Output Address MSB     | DDR3 destination address (upper 32b)          |
| others | Reserved               | —                                              |

DDR3 memory base: `0x80000000`. Full detail in `docs/axi_interface.md`.

---

## Running the Simulation

### Prerequisites
- Xilinx Vivado (2022.2+) with `xvlog`, `xelab`, `xsim` on PATH, **or**
- Questa/ModelSim with `vlib`, `vlog`, `vsim` on PATH

### Vivado (recommended — this is what was used to verify the design)

```bash
cd scripts
make -f Makefile.vivado compile    # Compile RTL + testbench
make -f Makefile.vivado simulate   # Run simulation, writes simulation.log
make -f Makefile.vivado wave       # Open waveform viewer (xsim GUI)
make -f Makefile.vivado clean      # Remove build artifacts
```

If `make` isn't available (e.g. plain Windows shell), run the equivalent commands
directly in the **Vivado Tcl Console**:

```tcl
cd {<path-to>/Stage2B_Submission/scripts}
file mkdir sim_vivado
cd sim_vivado
exec xvlog --sv ../../rtl/register_file.v ../../rtl/controller_fsm.v ../../rtl/compute_engine.v ../../rtl/axi_slave.v ../../rtl/axi_master.v ../../rtl/dma_read_engine.v ../../rtl/dma_write_engine.v ../../rtl/accelerator_top.v ../../tb/accelerator_tb.sv
exec xelab accelerator_tb -s accel_tb_snapshot -timescale 1ns/1ps -debug typical
exec xsim accel_tb_snapshot -runall -log simulation.log
```

### Questa/ModelSim

```bash
cd scripts
make -f Makefile.questa compile
make -f Makefile.questa simulate
make -f Makefile.questa wave
make -f Makefile.questa clean
```

### Expected Output

The testbench drives a full operation end-to-end and prints a PASS/FAIL summary.
A real passing run (Vivado xsim 2025.2) is saved at
[`docs/simulation_evidence/simulation.log`](docs/simulation_evidence/simulation.log); the
tail of that log:

```
========================================================
  SIMULATION RESULTS
========================================================
  Total latency   : 1240 ns (62 clock cycles @ 50 MHz)
  AXI Slave       : PASS (register writes/reads completed)
  AXI Master DMA  : PASS (DDR3 burst read/write completed)
  Compute Engine  : PASS (INT8 element-wise multiply)
  FSM Flow        : IDLE -> WAIT -> READ -> PROCESS -> WRITE -> DONE
========================================================
```

---

## Verification Summary

The design was iteratively debugged and re-simulated in Vivado xsim until the full
pipeline passed end-to-end. Verified behavior includes:

- AXI4 Slave register writes/reads, all OKAY responses
- AXI4 Master burst read/write to a behavioral DDR3 memory model (correct WLAST/BRESP handshaking)
- Full FSM sequencing: IDLE → WAIT_FOR_START → READ_MEMORY → PROCESS → WRITE_MEMORY → DONE → back to WAIT_FOR_START
- Bit-exact INT8 element-wise multiply with correct saturation (verified an overflow case:
  byte `0x40` × `0x02` would be 128, hardware correctly clamps to `0x7F`)
- Sticky DONE status bit correctly observed by a polling CPU read
- Measured total latency: **1240 ns / 62 clock cycles @ 50 MHz** for one full operation

See `docs/report.md` Section 4 for the full transaction timeline and output verification,
and Section 5 for current status / remaining work.

---

## Assumptions and Limitations

**Assumptions**
- VEGA SoC provides a standard AXI4 interconnect at 50 MHz
- DDR3 controller responds to AXI4 burst transactions without sustained back-pressure stalls
- Input data is pre-quantized to INT8 and stored contiguously in DDR3
- Burst length of 8 beats (64 bytes) is within DDR3 controller limits
- Single outstanding transaction per DMA direction

**Limitations**
- Compute engine performs element-wise multiply (not a full matrix multiply / systolic array)
- Fixed burst length of 8 beats; no variable-length transfer support
- Single-channel DMA (no concurrent read + write)
- No interrupt output — CPU must poll the status register
- No error handling for AXI SLVERR/DECERR responses
- Verified in RTL simulation only; not yet synthesized or run on actual VEGA SoC hardware
