# Custom Accelerator Submission — DVCon India 2026 Design & Verification Challenge

**Team design:** INT8 element-wise multiply accelerator (MobileCLIP FastViT INT8 kernel primitive) for the VEGA AS1061 RISC-V SoC.

This package is the **unmodified official DVCon_2026 project framework** with exactly two participant-owned parts replaced, as prescribed by the Rapid Guide:

1. `DVCon_SoC_SRC/ACCELERATOR_IP/` — the example accelerator is replaced by our custom RTL (9 Verilog files).
2. `Application/dummy_firmware_accelarator_64_64_matrix_20000/main.c` — the bare-metal test application, rebuilt with the provided toolchain/scripts; the resulting `rom_32KB_axi.mif` is installed in `RUN/` and `DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/`.

`Top.vhd`, `AS1061_SYSTEM_TOP.v`, the testbench, TCL scripts, constraints, and folder structure are **untouched**. The design is reproduced with the standard flow:

```
cd RUN
chmod +x run.sh   # needed once after extracting the zip (archive loses the exec bit)
./run.sh          # 1) Simulation -> 1) Vivado Simulation   (or 2) QuestaSim)
                  # 2) FPGA Implementation -> 1) Synthesis Only
```

The boot ROM image (`RUN/rom_32KB_axi.mif`) is prebuilt from `Application/.../main.c`,
so simulation works out of the box — no firmware rebuild required.

---

## 1. Accelerator Overview

The accelerator offloads the element-wise INT8 multiply-with-saturation primitive
used in MobileCLIP FastViT INT8 self-attention / pointwise-convolution inner loops.

```
AS1061 CPU ──AXI4 Slave (0x2004_0000)──> Register File ──> Controller FSM
                                                                │
                                                   ┌────────────┼────────────┐
                                                   ▼            ▼            ▼
                                              DMA Read      Compute      DMA Write
                                               Engine     Engine (8x     Engine
                                                   │       INT8 MAC)        │
                                                   └────AXI4 Master─────────┘
                                                             │
                                              SoC internal 128 KB RAM (0x2_0000)
```

- **AXI4 slave** (64-bit data, 64-bit address, 12-bit ID): CPU register access at base `0x2004_0000` (official VEGA SoC accelerator slot).
- **AXI4 master**: 8-beat INCR bursts (64 bytes) to the SoC-internal 128 KB RAM. **DDR3 is not used** — all data buffers reside in internal memory, so the design simulates and runs without the DDR3 controller/model being exercised.
- **Compute engine**: 8 parallel signed INT8 multipliers with saturation to [-128, 127], one 64-bit beat per cycle.
- **Controller FSM**: IDLE → WAIT → READ → PROCESS → WRITE → DONE.

### RTL files (`DVCon_SoC_SRC/ACCELERATOR_IP/`)

| File | Module | Purpose |
|---|---|---|
| `Accelerator_Top_wrapper.v` | `Accelerator_Top` | Port-exact drop-in for the example accelerator; binds to the component declared in `Top.vhd` |
| `accelerator_core.v` | `accelerator_core` | Integration of the submodules below |
| `axi_slave.v` | `axi_slave` | AXI4 slave, register access decode |
| `register_file.v` | `register_file` | Control/status + buffer address registers |
| `controller_fsm.v` | `controller_fsm` | Sequencing FSM |
| `dma_read_engine.v` | `dma_read_engine` | Dual-buffer burst reads of inputs A and B |
| `compute_engine.v` | `compute_engine` | 8× INT8 multiply with saturation |
| `dma_write_engine.v` | `dma_write_engine` | Result buffering and burst write |
| `axi_master.v` | `axi_master` | AXI4 master read/write burst FSMs |

## 2. Register Map (base `0x2004_0000`)

Bit semantics follow the official example accelerator, so firmware polls `(status & 0x2)`.

| Offset | Register | Description |
|---|---|---|
| 0x00 | Control/Status | [0]=START (W, auto-clear), [1]=DONE (R, sticky), [2]=BUSY (R) |
| 0x10 / 0x14 | Input A address LSB / MSB | RAM source address of input A |
| 0x1C / 0x20 | Input B address LSB / MSB | RAM source address of input B |
| 0x28 / 0x2C | Output C address LSB / MSB | RAM destination address |

## 3. Memory Map (internal RAM only)

| Address | Buffer |
|---|---|
| `0x0002_0000` | Input A — 64 bytes (INT8 values 1..64) |
| `0x0002_2000` | Input B — 64 bytes (INT8 value 2 in every byte) |
| `0x0002_4000` | Output C — 64 bytes (written by the accelerator) |

## 4. Bare-Metal Application (`Application/.../main.c`)

1. CPU fills A and B in internal RAM, clears C, flushes D-cache.
2. Programs buffer addresses, writes START (`0x1`) to `0x2004_0000`.
3. Polls DONE (`status & 0x2`).
4. Verifies all 64 result bytes against a software golden model
   (`C[k] = saturate_int8(A[k] * B[k])`, including the 64×2=128→127 saturation case)
   and prints `PASS` (or `FAIL:<n>`) plus first/last result words on the UART.

Rebuilding the firmware is **optional** (the compiled `.mif` is already installed in
`RUN/` and `DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/`). To rebuild from source, restore
`Application/toolchain-bare/` from the original DVCon_2026 distribution — it is omitted
from this package to keep the archive small — then:

```
cd Application && ./sim_app_compile_and_mif.sh
# MIF output: dummy_firmware_accelarator_64_64_matrix_20000/build/accelarator_test.hex.mif
# Copy it over RUN/rom_32KB_axi.mif and DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/rom_32KB_axi.mif
```

## 5. Simulation Results

Tool: **Vivado XSim 2025.2**, full-SoC `test_bench` (the organizers' testbench, unmodified),
driven entirely by the CPU executing our firmware from ROM. Evidence artifacts:
`GEN_BIT_OUT/sim_evidence/uart_out.vcd` and `simulation_result.txt`.

Accelerator control/status register (`0x2004_0000`) over simulation time:

```
t=100 us : ctrl_reg = 0x00000000   (processing)
t=200 us : ctrl_reg = 0x00000002   (DONE latched, bit[1]=1)
```

Firmware UART transcript (decoded from `uart_out.vcd`, 115740 baud):

```
S>
C0:8060402
C15:7f7e7c7a
PASS
```

Result verification (firmware on-CPU golden model, signed INT8 × INT8, saturating):

| Word | Input A | Input B | Output C | Expected bytes |
|---|---|---|---|---|
| 0  | `0x04030201` | `0x02020202` | `0x08060402` | 2, 4, 6, 8 ✓ |
| 15 | `0x403F3E3D` | `0x02020202` | `0x7f7e7c7a` | 127, 124, 126, 122 ✓ |

Word 15's high byte is the saturation proof: `64 × 2 = 128` overflows signed INT8 and is
correctly clamped to `127` (`0x7f`). The firmware verify loop found **zero mismatches** and
printed **`PASS`**. End-to-end path exercised: CPU boot → AXI4 register writes → accelerator
AXI4-master burst read from internal RAM → INT8 saturating multiply → burst write to
`0x2_4000` → sticky DONE → CPU poll/read-back/verify → `PASS`.

## 6. Synthesis Results

Official flow (judges' licensed environment): `RUN/run.sh` → Option 2 → `TCL/DVCon_SYN.tcl`,
part `xc7k325tffg900-2`, top `Top`; utilization reports land in `GEN_BIT_OUT/`.

Full-SoC synthesis of `xc7k325t` requires a licensed Vivado edition. For local resource
evidence, the accelerator was synthesized **out-of-context** on `xc7k160tffg676-2` (largest
license-free Kintex-7 in the local install, same 7-series fabric): **0 errors, 0 critical
warnings**. Measured cost of our logic:

| Resource | Used | % of xc7k160t | ≈ % of xc7k325t (target) |
|---|---|---|---|
| Slice LUTs | 1336 | 1.32% | ~0.66% |
| Slice Registers (FF) | 2797 | 1.38% | ~0.69% |
| Block RAM | 0 | 0% | 0% |
| DSP | 0 | 0% | 0% |

The accelerator adds well under 1% of the target device's LUTs/FFs and uses no BRAM or DSP
(the 8-bit multipliers map to LUT fabric), leaving the SoC resource envelope essentially
unchanged. Details: `GEN_BIT_OUT/accelerator_ooc_utilization.rpt` and `synthesis_notes.txt`.
