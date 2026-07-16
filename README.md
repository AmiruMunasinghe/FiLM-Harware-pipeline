# MobileCLIP FastViT Hardware Accelerator for VEGA SoC

A custom hardware accelerator targeting the VEGA Processor (AS1061, RISC-V RV64GC) for offloading MobileCLIP FastViT INT8 self-attention and pointwise convolution operations from the CPU to dedicated FPGA logic via AXI4 DMA.

Developed for the **DVCon India 2026 Hardware Design Contest**.

---

## Features

- **VEGA SoC Compatible** — 64-bit AXI4 interfaces, 12-bit AXI IDs, 50 MHz operation
- **AXI4 Slave** — CPU-accessible register file for configuration and status (base `0x20040000`, per the official VEGA SoC address map)
- **AXI4 Master** — DMA engine for burst reads/writes to the SoC-internal 128 KB RAM (`0x0002_0000`–`0x0003_FFFF`; DDR3 is not used)
- **INT8 Compute Engine** — 8 parallel INT8 multiply-accumulate units with saturation
- **Controller FSM** — 6-state pipeline: IDLE → WAIT → READ → PROCESS → WRITE → DONE
- **Modular Design** — 7 synthesizable Verilog modules
- **Simulation Ready** — Complete testbench with CPU BFM and DDR3 memory model

---

## Directory Structure

```
├── rtl/                          # Synthesizable RTL
│   ├── accelerator_top.v         # Top-level integration
│   ├── axi_slave.v               # AXI4 slave (CPU interface)
│   ├── axi_master.v              # AXI4 master (DDR3 DMA)
│   ├── register_file.v           # Memory-mapped registers
│   ├── controller_fsm.v          # Main sequencing FSM
│   ├── compute_engine.v          # INT8 MAC array
│   ├── dma_read_engine.v         # DMA read with dual buffering
│   └── dma_write_engine.v        # DMA write with burst buffering
├── tb/
│   └── accelerator_tb.sv         # SystemVerilog testbench
├── docs/
│   ├── report.md                 # Technical report (all deliverables)
│   └── axi_interface.md          # AXI interface documentation
├── scripts/
│   ├── Makefile.vivado            # Vivado xsim build
│   └── Makefile.questa            # Questa/ModelSim build
├── vivado_film/                   # Legacy Vivado project (Stage 2A/2B)
└── README.md
```

---

## VEGA SoC Architecture

| Parameter        | Value                |
|------------------|----------------------|
| Processor        | AS1061               |
| ISA              | RISC-V RV64GC        |
| Clock Frequency  | 50 MHz               |
| Bus Protocol     | AXI4                 |
| Data Bus Width   | 64-bit               |
| Address Bus Width| 64-bit               |
| AXI ID Width     | 12-bit               |

---

## Accelerator Architecture

```
AS1061 CPU ──AXI4 Slave──> Register File ──> Controller FSM
                                                   │
                                          ┌────────┼────────┐
                                          ▼        ▼        ▼
                                      DMA Read  Compute  DMA Write
                                       Engine   Engine    Engine
                                          │                  │
                                          └──AXI4 Master─────┘
                                                   │
                                              DDR3 Memory
```

### Data Flow
1. CPU configures input/output DDR3 addresses via AXI Slave
2. CPU sets START bit in control register
3. FSM triggers DMA read of Input A and Input B from DDR3
4. Compute engine performs INT8 element-wise multiplication with saturation
5. DMA write engine bursts results back to DDR3
6. FSM sets DONE flag; CPU polls and reads status

---

## Register Map

Base address: `0x20040000` (official VEGA SoC accelerator slot, `0x2004_0000`–`0x2004_FFFF`).
The control-bit layout matches the official DVCon example accelerator so firmware
can poll `(status & 0x2)` for completion.

| Offset | Register              | Description                                  |
|--------|-----------------------|----------------------------------------------|
| 0x00   | Control/Status        | [0]=Start(W, auto-clear), [1]=Done(R, sticky), [2]=Busy(R) |
| 0x04   | Reserved              | —                                            |
| 0x08   | Reserved              | —                                            |
| 0x0C   | Reserved              | —                                            |
| 0x10   | Input A Address LSB   | RAM source address for input A (lower 32b)   |
| 0x14   | Input A Address MSB   | RAM source address for input A (upper 32b)   |
| 0x18   | Reserved              | —                                            |
| 0x1C   | Input B Address LSB   | RAM source address for input B (lower 32b)   |
| 0x20   | Input B Address MSB   | RAM source address for input B (upper 32b)   |
| 0x24   | Reserved              | —                                            |
| 0x28   | Output Address LSB    | RAM destination address (lower 32b)          |
| 0x2C   | Output Address MSB    | RAM destination address (upper 32b)          |
| 0x30   | Reserved              | —                                            |

---

## Memory Map

Data buffers live in the SoC-internal 128 KB RAM; the DDR3 controller is not used
(constraint: DDR3 RAM unavailable on the evaluation setup).

| Address Range               | Device                                  |
|-----------------------------|-----------------------------------------|
| `0x20040000` – `0x20040030` | Accelerator registers (AXI4 slave)      |
| `0x00020000` – `0x0003FFFF` | Internal 128 KB RAM (data buffers)      |
| `0x00020000`                | Input A buffer (64 B)                   |
| `0x00022000`                | Input B buffer (64 B)                   |
| `0x00024000`                | Output C buffer (64 B)                  |

---

## Build Instructions

### Prerequisites
- **Vivado** (2022.2 or later) with `xvlog`, `xelab`, `xsim` in PATH
- **Questa/ModelSim** (optional alternative simulator)

### Using Vivado Simulator

```bash
cd scripts
make -f Makefile.vivado compile    # Compile RTL + testbench
make -f Makefile.vivado simulate   # Run simulation
make -f Makefile.vivado wave       # Open waveform viewer
make -f Makefile.vivado clean      # Remove build artifacts
```

### Using Questa/ModelSim

```bash
cd scripts
make -f Makefile.questa compile    # Compile RTL + testbench
make -f Makefile.questa simulate   # Run simulation
make -f Makefile.questa wave       # Open waveform viewer
make -f Makefile.questa clean      # Remove build artifacts
```

---

## Expected Simulation Flow

```
1. Reset (5 cycles)
2. CPU writes Input A address  → AXI Slave → Register 0x10/0x14
3. CPU writes Input B address  → AXI Slave → Register 0x1C/0x20
4. CPU writes Output address   → AXI Slave → Register 0x28/0x2C
5. CPU writes START=1          → AXI Slave → Register 0x00
6. DMA reads Input A from DDR3 → AXI Master → 8-beat INCR burst
7. DMA reads Input B from DDR3 → AXI Master → 8-beat INCR burst
8. Compute engine processes    → 8 INT8 element-wise multiplies
9. DMA writes results to DDR3  → AXI Master → 8-beat INCR burst
10. CPU polls status            → AXI Slave → Register 0x00, DONE=1
```

### Console Output
The testbench prints timestamped AXI transactions and a summary. Actual measured result
from Vivado xsim 2025.2 (see `docs/simulation_evidence/simulation.log` for the full log):
```
  Total latency   : 1240 ns (62 clock cycles @ 50 MHz)
  AXI Slave       : PASS
  AXI Master DMA  : PASS
  Compute Engine  : PASS
  FSM Flow        : IDLE -> WAIT -> READ -> PROCESS -> WRITE -> DONE
```

---

## Waveform Signals of Interest

| Signal Group     | Key Signals                                          |
|------------------|------------------------------------------------------|
| Clock/Reset      | `clk`, `rst_n`                                       |
| AXI Slave Write  | `s_axi_awvalid`, `s_axi_awready`, `s_axi_wdata`     |
| AXI Slave Read   | `s_axi_arvalid`, `s_axi_rdata`, `s_axi_rvalid`      |
| Register File    | `u_register_file/ctrl_reg`, `start`, `busy`, `done`  |
| FSM              | `u_controller_fsm/state`                             |
| AXI Master Read  | `m_axi_arvalid`, `m_axi_rdata`, `m_axi_rlast`       |
| AXI Master Write | `m_axi_awvalid`, `m_axi_wdata`, `m_axi_wlast`       |
| Compute          | `u_compute/data_a`, `u_compute/result`               |

---

## Assumptions

- The VEGA SoC provides a standard AXI4 interconnect at 50 MHz
- DDR3 controller responds to AXI4 burst transactions without back-pressure stalls
- Input data is pre-quantized to INT8 and stored contiguously in DDR3
- Burst length of 8 beats (64 bytes) is within DDR3 controller limits
- Single outstanding transaction per DMA direction

## Limitations

- Compute engine performs element-wise multiply (not full matrix multiply)
- Fixed burst length of 8 beats; does not support variable-length transfers
- Single-channel DMA (no concurrent read + write)
- No interrupt output (CPU must poll status register)
- No error handling for AXI SLVERR/DECERR responses
