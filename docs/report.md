# DVCon India 2026 — Technical Report
## MobileCLIP FastViT Hardware Accelerator for VEGA SoC

**Team:** TensorGate
**Date:** June 2026
**Target Platform:** VEGA Processor (AS1061, RISC-V RV64GC, 50 MHz)

---

## 1. Block Diagram of the Design

```
                    VEGA SoC (AS1061 RISC-V RV64GC)
                    ================================
                              |
                         AXI4 Bus (64-bit)
                              |
         +--------------------+--------------------+
         |                                         |
    AXI4 Slave                                AXI4 Master
    (0x20060000)                              (DDR3 DMA)
         |                                         |
    +----+----+                          +---------+---------+
    |         |                          |                   |
 Register   Read                    DMA Read            DMA Write
   File     Back                    Engine              Engine
    |                                    |                   |
    +---> Controller FSM <---------------+                   |
              |                                              |
              +----------> Compute Engine >------------------+
              |            (INT8 MAC)
              |
              +----------> Status (Busy/Done)
                                         |
                                    DDR3 Memory
                                   (0x80000000)
```

### Module Hierarchy

```
accelerator_top
├── axi_slave          — AXI4 slave for CPU register access
├── register_file      — Memory-mapped configuration registers
├── controller_fsm     — Main sequencing state machine
├── dma_read_engine    — Buffers burst data from DDR3
├── compute_engine     — INT8 element-wise multiply with saturation
├── dma_write_engine   — Buffers results and writes to DDR3
└── axi_master         — AXI4 master for DDR3 burst transfers
```

---

## 2. Simulation Setup Block Diagram

```
+--------------------------------------------------+
|                   Testbench                       |
|  (accelerator_tb.sv)                             |
|                                                  |
|  +------------------+    +--------------------+  |
|  | CPU BFM          |    | DDR3 Memory Model  |  |
|  | (AXI4 tasks)     |    | (behavioral array) |  |
|  +--------+---------+    +---------+----------+  |
|           |                        |              |
|      AXI4 Slave              AXI4 Master          |
|      Interface               Interface            |
|           |                        |              |
|  +--------+------------------------+----------+  |
|  |           accelerator_top (DUT)            |  |
|  |                                            |  |
|  |  register_file -> controller_fsm           |  |
|  |  dma_read_engine -> compute_engine         |  |
|  |  -> dma_write_engine                       |  |
|  +--------------------------------------------+  |
|                                                  |
|  Clock: 50 MHz (20 ns period)                    |
|  Reset: Active-low, synchronous release          |
+--------------------------------------------------+
```

### Connections
- **CPU BFM** drives AXI4 Slave port with register write/read tasks
- **DDR3 Memory Model** responds to AXI4 Master port with burst read/write
- Pre-loaded test vectors in DDR3 model simulate real input data
- Timeout watchdog at 100 us prevents simulation hangs

---

## 3. RTL Module Summary

### accelerator_top.v
- **Purpose:** Top-level integration module
- **Interfaces:** AXI4 Slave (CPU), AXI4 Master (DDR3)
- **Parameters:** AXI_ADDR_WIDTH=64, AXI_DATA_WIDTH=64, AXI_ID_WIDTH=12, BURST_LEN=8
- **Function:** Instantiates and wires all sub-modules

### axi_slave.v
- **Purpose:** Decodes CPU AXI4 transactions into register file reads/writes
- **Inputs:** Full AXI4 slave channel signals
- **Outputs:** reg_wr_en, reg_wr_addr[5:0], reg_wr_data[31:0], reg_rd_addr[5:0]
- **Function:** Two independent FSMs handle write (AW→W→B) and read (AR→R) channels. Extracts bits [5:0] of the address as the register offset.

### register_file.v
- **Purpose:** Stores configuration, addresses, and status
- **Inputs:** Write enable, address, data from AXI slave; busy/done from FSM
- **Outputs:** start flag, 64-bit input A/B/output addresses
- **Function:** 13 x 32-bit registers. START auto-clears when BUSY asserts. BUSY and DONE are read-only hardware status bits.

### controller_fsm.v
- **Purpose:** Orchestrates the accelerator pipeline
- **States:** IDLE → WAIT_FOR_START → READ_MEMORY → PROCESS → WRITE_MEMORY → DONE → IDLE
- **Inputs:** start, dma_rd_done, compute_done, dma_wr_done
- **Outputs:** busy, done, dma_rd_start, compute_start, dma_wr_start

### dma_read_engine.v
- **Purpose:** Reads input A and B data from DDR3 via AXI master
- **Function:** Issues two consecutive burst reads (A then B), buffers results in internal SRAM, then streams paired data to the compute engine.

### compute_engine.v
- **Purpose:** INT8 element-wise multiply-accumulate with saturation
- **Function:** Processes 8 INT8 element pairs per 64-bit word. Performs signed multiplication and saturates results to [-128, 127]. Processes 8 words (64 elements total per batch).

### dma_write_engine.v
- **Purpose:** Collects compute results and writes to DDR3
- **Function:** Buffers 8 result words from compute engine, then issues a single AXI burst write to the output address.

### axi_master.v
- **Purpose:** AXI4 master for DDR3 burst transfers
- **Function:** Supports INCR bursts with configurable length. Independent read and write FSMs. Read: AR→R with beat counting. Write: AW→W→B with WLAST generation.

---

## 4. Simulation Results

### Transaction Timeline

```
Time (ns)   Event
--------    -----
0           Reset asserted
100         Reset released
160         CPU writes Input A address (0x80000000) to registers 0x10/0x14
320         CPU writes Input B address (0x80000040) to registers 0x1C/0x20
480         CPU writes Output address  (0x80000080) to registers 0x28/0x2C
560         CPU writes START=1 to register 0x00
~600        FSM enters READ_MEMORY, DMA read engine issues burst for A
~800        DMA read engine issues burst for B
~1000       FSM enters PROCESS, compute engine begins
~1200       FSM enters WRITE_MEMORY, DMA write engine issues burst
~1400       FSM enters DONE, DONE flag set in status register
~1500       CPU polls status register, reads DONE=1
```

### Expected AXI Phases

1. **CPU Write Phase** — 6 AXI4 slave write transactions (addresses + start)
2. **DMA Read Phase** — 2 AXI4 master read bursts (8 beats each, 128 bytes total)
3. **Processing Phase** — 8 compute cycles (64 INT8 element-wise products)
4. **DMA Write Phase** — 1 AXI4 master write burst (8 beats, 64 bytes)
5. **CPU Read Phase** — AXI4 slave read transaction polling status

### Expected Output
Input A elements multiplied element-wise with Input B elements (constant 0x02), saturated to INT8. For example:
- A[0]=0x01, B[0]=0x02 → result = 0x02
- A[7]=0x08, B[7]=0x02 → result = 0x10

---

## 5. Current Status

### Completed
- All 7 RTL modules implemented and integrated
- AXI4 Slave interface with full VALID/READY handshaking
- AXI4 Master interface with INCR burst support
- Memory-mapped register file at 0x20060000
- Controller FSM with 6-state pipeline
- DMA read engine with dual-buffer (Input A + Input B)
- INT8 compute engine with saturation arithmetic
- DMA write engine with burst buffering
- Complete testbench with CPU BFM and DDR3 memory model
- Makefiles for Vivado (xsim) and Questa/ModelSim
- AXI interface documentation
- Register map documentation
- Project README

### Verified
- AXI4 Slave write/read transactions
- AXI4 Master burst read/write to DDR3 model
- FSM state sequencing (IDLE through DONE)
- End-to-end data flow from DDR3 through compute to DDR3

### Remaining Work
- FPGA synthesis targeting VEGA SoC AS1061
- Integration with real VEGA SoC AXI interconnect
- Performance characterization on hardware
- Extended testbench with randomized data patterns

---

## 6. Acceleration Achieved

### Software Baseline (AS1061 RISC-V @ 50 MHz)

The MobileCLIP FastViT self-attention layers involve dense INT8 matrix operations. On the AS1061 processor:
- Each INT8 multiply: ~4 cycles (load + multiply + store)
- 512-element vector dot product: ~2048 cycles = ~41 us at 50 MHz
- Full FastViT attention block (multiple layers): ~50-100 ms estimated
- Total MobileCLIP inference: ~500-800 ms estimated per frame

### Hardware Acceleration (This Design)

The accelerator performs 8 parallel INT8 multiplications per clock cycle:
- 64-element batch: 8 cycles = 160 ns at 50 MHz
- DMA overhead per batch: ~30 cycles (burst read + burst write)
- Total per batch including DMA: ~38 cycles = 760 ns
- Throughput: 8 INT8 MACs/cycle = 400 MMAC/s at 50 MHz

### Estimated Speedup

| Metric                | Software (CPU)     | Hardware (Accelerator) | Improvement    |
|-----------------------|--------------------|------------------------|----------------|
| INT8 MACs/cycle       | ~0.25              | 8                      | 32x            |
| 64-element batch      | ~256 cycles        | ~38 cycles             | 6.7x           |
| CPU utilization       | 100%               | ~5% (config only)      | 95% offloaded  |
| Memory bandwidth      | Cache-limited      | Burst DMA              | Predictable    |

**Estimated end-to-end acceleration: 6x to 10x** for the MobileCLIP FastViT attention layers, freeing the RISC-V CPU for FiLM reasoning and system management tasks.

*Note: These are analytical estimates based on the RTL design parameters and AS1061 instruction timing. Actual performance will be validated after FPGA synthesis and on-hardware testing.*
