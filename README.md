# FiLM Task-Aware Reasoning Accelerator for VEGA SoC

A custom hardware accelerator targeting the VEGA Processor (AS1061, RISC-V RV64GC) that executes the complete **FiLM task-conditioned reasoning pipeline** (γ/β generator MLPs, feature-wise modulation, scorer MLP, and hardware top-K object selection) entirely in INT8 fixed-point, plus a standalone INT8 GEMM engine demonstrated on a real MobileCLIP FastViT self-attention projection layer.

All compute is **bit-exact against a NumPy integer reference model** derived from the trained PyTorch weights (`film_final.pth`, 690K parameters, 0.3015 mAP@0.5 on COCO-Tasks), and the INT8 quantisation preserves 13/14 top-1 task agreement (0.992 mean rank correlation) versus FP32.

Developed for the **DVCon India 2026 Hardware Design Contest** (Submission 47).

---

## Features

- **VEGA SoC Compatible** — 64-bit AXI4 interfaces, 12-bit AXI IDs, 50 MHz operation
- **AXI4 Slave** — CPU-accessible register file for configuration and status (base `0x20060000`)
- **AXI4 Master** — DMA engine for DDR3 burst reads/writes (base `0x80000000`)
- **FiLM Reasoning Engine** — all 7 linear layers (512→256→512 γ/β generators, 512→256→128→1 scorer) + element-wise γ·x+β modulation in hardware
- **16×16 INT8 MAC Array** — 256 MACs/cycle shared across all layers, INT32 accumulate, per-channel bias + fixed-point requantisation (TFLite-style M0/shift)
- **Text-Embedding BRAM Cache** — all 14 COCO-Tasks embeddings on-chip (7 KB); no text encoder at inference
- **Hardware Object Ranking** — 16-entry bitonic sorting network, full sort in 10 cycles
- **Per-Object DMA Fetch** — streams N×512-byte crop embeddings from DDR3 (8-burst sequences)
- **Legacy Mode** — original 8-wide INT8 element-wise multiply engine retained (mode 0)
- **Bit-Exact Verification** — xsim output compared word-for-word against NumPy golden vectors generated from real MobileCLIP crop embeddings

---

## Directory Structure

```
├── rtl/                          # Synthesizable RTL
│   ├── accelerator_top.v         # Top-level integration
│   ├── axi_slave.v               # AXI4 slave (CPU interface)
│   ├── axi_master.v              # AXI4 master (DDR3 DMA)
│   ├── register_file.v           # Memory-mapped registers
│   ├── controller_fsm.v          # Main sequencing FSM
│   ├── compute_engine.v          # INT8 element-wise multiply (legacy mode)
│   ├── film_engine.v             # FiLM reasoning engine (MLPs + modulation FSM)
│   ├── film_mac_array.v          # 16x16 INT8 MAC array (256 MACs/cycle)
│   ├── film_requant.v            # Fixed-point requantiser (bias + M0/shift + ReLU)
│   ├── bitonic_sorter16.v        # 16-entry bitonic sort (10 cycles)
│   ├── film_dma_fetch.v          # Multi-burst object embedding fetcher
│   ├── dma_read_engine.v         # DMA read with dual buffering (legacy mode)
│   └── dma_write_engine.v        # DMA write with burst buffering
├── tb/
│   └── accelerator_tb.sv         # SystemVerilog testbench (4 tests incl. FiLM)
├── docs/
│   └── axi_interface.md          # AXI interface + register map documentation
├── scripts/
│   ├── Makefile.vivado            # Vivado xsim build
│   └── Makefile.questa            # Questa/ModelSim build
├── vivado_film/
│   ├── hdl/fastvit_mac_wrapper.v  # Standalone GEMM engine (real FastViT layer)
│   ├── hdl/tb_fastvit.sv          # Bit-exact GEMM testbench
│   ├── python/export_film_hw.py   # Quantise FiLM model, export ROMs + golden vectors
│   ├── python/export_fastvit_hw.py# Extract + quantise a real MobileCLIP layer
│   ├── python/film_hw/            # Generated ROM hex, params, golden vectors
│   └── run_synth_ooc.tcl          # OOC synthesis for Genesys-2 (K7 325T)
├── report/
│   └── DVCon_Stage2B_Report.tex   # LaTeX report (deliverables 6a–6f)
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

Base address: `0x20060000`

| Offset | Register              | Description                                 |
|--------|-----------------------|---------------------------------------------|
| 0x00   | Control/Status        | [0]=Start(W), [1]=Busy(R), [2]=Done(R)      |
| 0x04   | Mode                  | [1:0]: 0=element-wise multiply, 1=FiLM      |
| 0x08   | FiLM Config           | [3:0]=task_id (0..13), [12:8]=num_objects   |
| 0x0C   | Reserved              | —                                           |
| 0x10   | Input A Address LSB   | Input A / object-embedding base (lower 32b) |
| 0x14   | Input A Address MSB   | DDR3 source address for input A (upper 32b) |
| 0x18   | Reserved              | —                                           |
| 0x1C   | Input B Address LSB   | DDR3 source address for input B (lower 32b) |
| 0x20   | Input B Address MSB   | DDR3 source address for input B (upper 32b) |
| 0x24   | Reserved              | —                                           |
| 0x28   | Output Address LSB    | DDR3 destination address (lower 32b)        |
| 0x2C   | Output Address MSB    | DDR3 destination address (upper 32b)        |
| 0x30   | Result (RO)           | [7:0]=best object index, [15:8]=best logit  |

---

## Memory Map

| Address Range               | Device                      |
|-----------------------------|-----------------------------|
| `0x20060000` – `0x20060030` | Accelerator registers       |
| `0x80000000` – `0xFFFFFFFF` | DDR3 memory (data buffers)  |

---

## Build Instructions

### Prerequisites
- **Vivado** (2024.2 or later) with `xvlog`, `xelab`, `xsim` in PATH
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

### Mode 0 — element-wise multiply (legacy, tests 1–3)

```
1. Reset (5 cycles)
2. CPU writes Input A/B and Output addresses (0x10..0x2C)
3. CPU writes START=1
4. DMA reads A and B (two 8-beat INCR bursts), compute, DMA write back
5. CPU polls DONE                        → 62 cycles end to end
```

### Mode 1 — FiLM task-conditioned inference (test 4)

```
1. CPU writes MODE=1 (0x04), task_id + num_objects (0x08),
   object-embedding base (0x10), output address (0x28)
2. CPU writes START=1
3. film_engine: task embedding from BRAM → gamma/beta MLPs
4. Per object: 512 B DMA fetch → gamma*x+beta modulation → scorer MLP
5. Bitonic sort (10 cycles) → 8-word result burst to DDR3
6. CPU polls DONE, reads best {index, logit} from 0x30
```

### Console Output (measured, xsim 2024.2)
```
  TEST 1: PASS                                (62 cycles)
  TEST 2: PASS (all elements saturated to -128)
  TEST 3: PASS (all elements saturated to +127)
  FiLM inference latency: 721560 ns (36078 cycles @ 50 MHz)
  TEST 4: PASS (bit-exact vs NumPy INT8 golden model)
  RESULT reg: best object index 15, logit 11  OK
  *** ALL TESTS PASSED ***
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
| Compute (mode 0) | `u_compute/data_a`, `u_compute/result`               |
| FiLM Engine      | `u_film/state`, `u_film/layer_idx`, `u_film/obj_idx` |
| FiLM Results     | `u_film/best_idx`, `u_film/best_logit`, `u_film/result_valid` |
| Bitonic Sorter   | `u_film/u_sort/out_valid`, `u_film/u_sort/sorted_idx` |

---

## Assumptions

- The VEGA SoC provides a standard AXI4 interconnect at 50 MHz
- DDR3 controller responds to AXI4 burst transactions without back-pressure stalls
- Input data is pre-quantized to INT8 and stored contiguously in DDR3
- Burst length of 8 beats (64 bytes) is within DDR3 controller limits
- Single outstanding transaction per DMA direction

## Limitations

- Maximum 16 object proposals per frame (bitonic network size; per proposal design)
- FiLM weights are ROM-resident: retraining requires regenerating hex and re-synthesizing
- Free-text tasks require the CPU to supply an embedding quantised with the
  exported common text scale (the 14 COCO-Tasks are cached on chip)
- Fixed burst length of 8 beats; does not support variable-length transfers
- Single-channel DMA (no concurrent read + write)
- No interrupt output (CPU must poll status register)
- No error handling for AXI SLVERR/DECERR responses

---

## Measured Results Summary (xsim 2024.2)

| Metric | Value |
|--------|-------|
| FiLM inference (16 objects, incl. DMA) | 36,078 cycles = 721.6 µs @ 50 MHz (~1,386 inf/s) |
| Bit-exactness | All 8 output words + RESULT reg match NumPy golden model |
| INT8 vs FP32 ranking | 13/14 top-1 agreement, 0.992 mean rank correlation |
| FastViT 512×512 GEMM (real weights) | 1,666 cycles, 157 sustained MACs/cycle, bit-exact |
| Legacy element-wise op | 62 cycles / 64 INT8 products |
| Synthesis (OOC, Kintex-7 @ 50 MHz) | 25,935 LUTs, 244.5 BRAM, 5 DSPs; WNS +1.48 ns; 0.60 W |
