# AXI Interface Documentation

## Overview

The MobileCLIP FastViT accelerator exposes two AXI4 interfaces to integrate with the VEGA SoC (AS1061 RISC-V RV64GC processor):

1. **AXI4 Slave** — CPU-facing configuration and status interface
2. **AXI4 Master** — DMA engine for DDR3 burst transfers

Both interfaces operate at 50 MHz with 64-bit data buses, 64-bit address buses, and 12-bit AXI IDs.

---

## AXI4 Slave Interface

### Purpose
The CPU uses this interface to configure the accelerator, trigger execution, and poll completion status.

### Memory Map
Base address: `0x20060000`

| Offset | Register              | Access | Description                           |
|--------|-----------------------|--------|---------------------------------------|
| 0x00   | Control/Status        | R/W    | [0]=Start, [1]=Busy(RO), [2]=Done(RO)|
| 0x04   | Mode                  | R/W    | [1:0]: 0=element-wise INT8 multiply, 1=FiLM reasoning pipeline |
| 0x08   | FiLM Config           | R/W    | [3:0]=task_id (0..13), [12:8]=num_objects (1..16) |
| 0x0C   | Reserved              | R/W    | Reserved for future use               |
| 0x10   | Input A Address LSB   | R/W    | Lower 32 bits of input A DDR3 address (FiLM mode: object-embedding base, N x 512 B) |
| 0x14   | Input A Address MSB   | R/W    | Upper 32 bits of input A DDR3 address |
| 0x18   | Reserved              | R/W    | Reserved for future use               |
| 0x1C   | Input B Address LSB   | R/W    | Lower 32 bits of input B DDR3 address (unused in FiLM mode) |
| 0x20   | Input B Address MSB   | R/W    | Upper 32 bits of input B DDR3 address |
| 0x24   | Reserved              | R/W    | Reserved for future use               |
| 0x28   | Output Address LSB    | R/W    | Lower 32 bits of output DDR3 address  |
| 0x2C   | Output Address MSB    | R/W    | Upper 32 bits of output DDR3 address  |
| 0x30   | Result                | RO     | [7:0]=best object index, [15:8]=best logit (INT8), valid after DONE in FiLM mode |

### FiLM Mode Output Layout (8 x 64-bit burst at Output Address)

| Word | Content                                                          |
|------|------------------------------------------------------------------|
| 0-1  | 16 INT8 logits, object i at byte i (absent objects read -128)    |
| 2    | Ranking: nibble s = object index of rank s (rank 0 = best)       |
| 3    | [7:0]=best index, [15:8]=best logit, rest zero                   |
| 4-7  | Zero (reserved)                                                  |

### Control Register (0x00) Bit Fields
| Bit | Name  | Type | Description                              |
|-----|-------|------|------------------------------------------|
| 0   | START | R/W  | Write 1 to begin. Auto-clears when busy. |
| 1   | BUSY  | RO   | 1 while accelerator is processing.       |
| 2   | DONE  | RO   | 1 when processing is complete.           |
| 31:3| —     | RO   | Reserved, read as zero.                  |

### Write Transaction Flow
```
CPU                          AXI Slave
 |--- AWADDR + AWVALID --->|
 |<-- AWREADY -------------|
 |--- WDATA + WVALID ----->|
 |<-- WREADY --------------|
 |<-- BVALID + BRESP ------|
 |--- BREADY ------------->|
```

### Read Transaction Flow
```
CPU                          AXI Slave
 |--- ARADDR + ARVALID --->|
 |<-- ARREADY -------------|
 |<-- RDATA + RVALID ------|
 |--- RREADY ------------->|
```

### Signal List

| Signal        | Width | Direction | Description                |
|---------------|-------|-----------|----------------------------|
| s_axi_awid    | 12    | Input     | Write address ID           |
| s_axi_awaddr  | 64    | Input     | Write address              |
| s_axi_awlen   | 8     | Input     | Burst length (beats - 1)   |
| s_axi_awsize  | 3     | Input     | Beat size (log2 bytes)     |
| s_axi_awburst | 2     | Input     | Burst type (INCR=01)       |
| s_axi_awvalid | 1     | Input     | Write address valid        |
| s_axi_awready | 1     | Output    | Write address ready        |
| s_axi_wdata   | 64    | Input     | Write data                 |
| s_axi_wstrb   | 8     | Input     | Write byte strobes         |
| s_axi_wlast   | 1     | Input     | Last write beat            |
| s_axi_wvalid  | 1     | Input     | Write data valid           |
| s_axi_wready  | 1     | Output    | Write data ready           |
| s_axi_bid     | 12    | Output    | Write response ID          |
| s_axi_bresp   | 2     | Output    | Write response (OKAY=00)   |
| s_axi_bvalid  | 1     | Output    | Write response valid       |
| s_axi_bready  | 1     | Input     | Write response ready       |
| s_axi_arid    | 12    | Input     | Read address ID            |
| s_axi_araddr  | 64    | Input     | Read address               |
| s_axi_arlen   | 8     | Input     | Burst length               |
| s_axi_arsize  | 3     | Input     | Beat size                  |
| s_axi_arburst | 2     | Input     | Burst type                 |
| s_axi_arvalid | 1     | Input     | Read address valid         |
| s_axi_arready | 1     | Output    | Read address ready         |
| s_axi_rid     | 12    | Output    | Read response ID           |
| s_axi_rdata   | 64    | Output    | Read data                  |
| s_axi_rresp   | 2     | Output    | Read response              |
| s_axi_rlast   | 1     | Output    | Last read beat             |
| s_axi_rvalid  | 1     | Output    | Read data valid            |
| s_axi_rready  | 1     | Input     | Read data ready            |

---

## AXI4 Master Interface

### Purpose
The DMA engines use this interface to perform burst reads from and writes to DDR3 memory.

### Memory Map
DDR3 base address: `0x80000000`

### Burst Configuration
| Parameter     | Value   | Description                        |
|---------------|---------|------------------------------------|
| Burst Type    | INCR    | Incrementing address burst         |
| Burst Length   | 8 beats | 8 x 64-bit = 64 bytes per burst   |
| Beat Size     | 8 bytes | 64-bit data width (AWSIZE=011)     |
| Total/burst   | 64 B    | Per burst transfer size            |

### Read Burst Flow (DMA Read from DDR3)
```
Accelerator                  DDR3 Controller
 |--- ARADDR + ARLEN=7 --->|
 |<-- ARREADY -------------|
 |<-- RDATA[0] + RVALID ---|  beat 0
 |--- RREADY ------------->|
 |<-- RDATA[1] + RVALID ---|  beat 1
 |--- RREADY ------------->|
 |          ...             |  beats 2-6
 |<-- RDATA[7] + RLAST ----|  beat 7
 |--- RREADY ------------->|
```

### Write Burst Flow (DMA Write to DDR3)
```
Accelerator                  DDR3 Controller
 |--- AWADDR + AWLEN=7 --->|
 |<-- AWREADY -------------|
 |--- WDATA[0] + WVALID -->|  beat 0
 |<-- WREADY --------------|
 |          ...             |  beats 1-6
 |--- WDATA[7] + WLAST --->|  beat 7
 |<-- WREADY --------------|
 |<-- BVALID + BRESP ------|
 |--- BREADY ------------->|
```

### Signal List

| Signal        | Width | Direction | Description                |
|---------------|-------|-----------|----------------------------|
| m_axi_awid    | 12    | Output    | Write address ID           |
| m_axi_awaddr  | 64    | Output    | Write address              |
| m_axi_awlen   | 8     | Output    | Burst length (beats - 1)   |
| m_axi_awsize  | 3     | Output    | Beat size                  |
| m_axi_awburst | 2     | Output    | Burst type (INCR)          |
| m_axi_awvalid | 1     | Output    | Write address valid        |
| m_axi_awready | 1     | Input     | Write address ready        |
| m_axi_wdata   | 64    | Output    | Write data                 |
| m_axi_wstrb   | 8     | Output    | Write strobes (all 1s)     |
| m_axi_wlast   | 1     | Output    | Last write beat            |
| m_axi_wvalid  | 1     | Output    | Write valid                |
| m_axi_wready  | 1     | Input     | Write ready                |
| m_axi_bid     | 12    | Input     | Write response ID          |
| m_axi_bresp   | 2     | Input     | Write response             |
| m_axi_bvalid  | 1     | Input     | Write response valid       |
| m_axi_bready  | 1     | Output    | Write response ready       |
| m_axi_arid    | 12    | Output    | Read address ID            |
| m_axi_araddr  | 64    | Output    | Read address               |
| m_axi_arlen   | 8     | Output    | Burst length               |
| m_axi_arsize  | 3     | Output    | Beat size                  |
| m_axi_arburst | 2     | Output    | Burst type                 |
| m_axi_arvalid | 1     | Output    | Read address valid         |
| m_axi_arready | 1     | Input     | Read address ready         |
| m_axi_rid     | 12    | Input     | Read response ID           |
| m_axi_rdata   | 64    | Input     | Read data                  |
| m_axi_rresp   | 2     | Input     | Read response              |
| m_axi_rlast   | 1     | Input     | Last read beat             |
| m_axi_rvalid  | 1     | Input     | Read valid                 |
| m_axi_rready  | 1     | Output    | Read ready                 |

---

## End-to-End Transaction Flow

```
1. CPU writes Input A address   -> AXI Slave -> Register File (0x10, 0x14)
2. CPU writes Input B address   -> AXI Slave -> Register File (0x1C, 0x20)
3. CPU writes Output address    -> AXI Slave -> Register File (0x28, 0x2C)
4. CPU writes START=1           -> AXI Slave -> Register File (0x00)
5. FSM transitions: WAIT_START -> READ_MEMORY
6. DMA Read Engine              -> AXI Master -> DDR3 burst read (Input A)
7. DMA Read Engine              -> AXI Master -> DDR3 burst read (Input B)
8. FSM transitions: READ_MEMORY -> PROCESS
9. Compute Engine processes data (INT8 element-wise multiply with saturation)
10. FSM transitions: PROCESS -> WRITE_MEMORY
11. DMA Write Engine            -> AXI Master -> DDR3 burst write (Output)
12. FSM transitions: WRITE_MEMORY -> DONE
13. CPU polls Control register  -> AXI Slave -> reads DONE=1
14. FSM transitions: DONE -> IDLE
```
