# Custom Accelerator Submission — DVCon India 2026 Design & Verification Challenge

**Team design:** FiLM task-conditioned reasoning accelerator (MobileCLIP FastViT INT8 pipeline) for the VEGA AS1061 RISC-V SoC.

This package is the **unmodified official DVCon_2026 project framework** with exactly two participant-owned parts replaced, as prescribed by the Rapid Guide:

1. `DVCon_SoC_SRC/ACCELERATOR_IP/` — the example accelerator is replaced by our custom RTL (14 Verilog files + 4 generated includes).
2. `Application/dummy_firmware_accelarator_64_64_matrix_20000/main.c` — the bare-metal test application (plus the generated `include/film_test_vectors.h`), rebuilt with the provided Linux toolchain; the resulting `rom_32KB_axi.mif` (2310/4096 ROM rows, FiLM vectors in `.rodata` verified present in the boot image) is installed in `RUN/` and `DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/`.

`Top.vhd`, `AS1061_SYSTEM_TOP.v`, the testbench, TCL scripts, constraints, and folder structure are **untouched**. The design is reproduced with the standard flow:

```
cd RUN
chmod +x run.sh   # needed once after extracting the zip (archive loses the exec bit)
./run.sh          # 1) Simulation -> 1) Vivado Simulation   (or 2) QuestaSim)
                  # 2) FPGA Implementation -> 1) Synthesis Only
```

> **Firmware note:** the prebuilt `RUN/rom_32KB_axi.mif` already contains both
> self-tests (element-wise + FiLM), so simulation works out of the box. To rebuild
> from source, restore `Application/toolchain-bare/` from the original DVCon_2026
> distribution (Linux x86-64), then
> `cd Application && ./sim_app_compile_and_mif.sh` and copy the generated `.mif`
> over `RUN/rom_32KB_axi.mif` and
> `DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/rom_32KB_axi.mif`.

---

## 1. Accelerator Overview

The accelerator executes the **FiLM (Feature-wise Linear Modulation) task-conditioned
reasoning pipeline** of our MobileCLIP FastViT system fully in hardware, entirely in
INT8/INT32 fixed-point:

```
  gamma = W_g2 @ relu(W_g1 @ t + b_g1) + b_g2          (512 -> 256 -> 512)
  beta  = W_b2 @ relu(W_b1 @ t + b_b1) + b_b2          (512 -> 256 -> 512)
  for each object i (DMA-fetched, 512 B each):
      m_i   = requant(gamma * x_i + beta)               (element-wise FiLM)
      h1    = relu(W_s1 @ m_i + b_s1)                   (512 -> 256)
      h2    = relu(W_s2 @ h1  + b_s2)                   (256 -> 128)
      logit = W_s3 @ h2 + b_s3                          (128 -> 1)
  bitonic sort of the 16 logits, best object emitted
```

- **AXI4 slave** (64-bit data, 64-bit address, 12-bit ID): CPU register access at
  base `0x2004_0000` (official VEGA SoC accelerator slot), with correct byte-lane
  handling for the CPU's narrow 32-bit accesses on the 64-bit bus.
- **AXI4 master**: 8-beat INCR bursts (64 bytes). All data buffers reside in the
  SoC-internal 128 KB RAM — **DDR3 is not used**.
- **Compute core**: `film_mac_array` — 16 lanes x 16 INT8 MACs = **256 MACs/cycle**,
  shared across all 7 linear layers; shared requantizer; 10-cycle bitonic sorter.
- **On-chip model storage**: ~690 KB weight ROM, requant ROM and a 14-task text
  embedding cache (7 KB), so no text encoder runs at inference time. ROM images are
  **embedded as generated Verilog includes** (`film_*_init.vh`) so the official TCL
  flow needs no external data files.
- **Legacy mode kept**: mode 0 preserves the Stage 2B INT8 element-wise multiply
  datapath, so the original example-accelerator-style test still runs unchanged.
- **Controller FSM**: IDLE → WAIT → [READ] → PROCESS → WRITE → DONE
  (READ is skipped in FiLM mode; the engine performs its own object fetches).

### RTL files (`DVCon_SoC_SRC/ACCELERATOR_IP/`)

| File | Module | Purpose |
|---|---|---|
| `Accelerator_Top_wrapper.v` | `Accelerator_Top` | Port-exact drop-in for the example accelerator; binds to the component declared in `Top.vhd` |
| `accelerator_core.v` | `accelerator_core` | Integration: slave/regs/FSM, mode mux between legacy + FiLM paths |
| `axi_slave.v` | `axi_slave` | AXI4 slave, 64-bit rows, narrow-access byte-lane decode |
| `register_file.v` | `register_file` | Control/status + addresses + FiLM mode/config/result |
| `controller_fsm.v` | `controller_fsm` | Sequencing FSM (legacy + FiLM start/done) |
| `dma_read_engine.v` | `dma_read_engine` | Legacy dual-buffer burst reads (mode 0) |
| `compute_engine.v` | `compute_engine` | 8× INT8 multiply with saturation (mode 0) |
| `film_engine.v` | `film_engine` | FiLM pipeline: MLPs, modulation, scorer, sort (mode 1) |
| `film_mac_array.v` | `film_mac_array` | 256 INT8 MACs/cycle systolic-style array |
| `film_requant.v` | `film_requant` | Shared INT32→INT8 requantizer (M0/shift/bias/ReLU) |
| `film_dma_fetch.v` | `film_dma_fetch` | 512 B object embedding burst fetcher |
| `bitonic_sorter16.v` | `bitonic_sorter16` | 16-way bitonic sorter (10 cycles) |
| `dma_write_engine.v` | `dma_write_engine` | Result buffering and burst write |
| `axi_master.v` | `axi_master` | AXI4 master read/write burst FSMs |
| `film_params.vh`, `film_*_init.vh` | — | Generated layer parameters and embedded ROM images |

## 2. Register Map (base `0x2004_0000`)

Control/status bit semantics follow the official example accelerator, so firmware
polls `(status & 0x2)`.

| Offset | Register | Description |
|---|---|---|
| 0x00 | Control/Status | [0]=START (W, auto-clear), [1]=DONE (R, sticky), [2]=BUSY (R) |
| 0x04 | Mode | [1:0]: 0 = element-wise multiply, 1 = FiLM pipeline |
| 0x08 | FiLM config | [3:0]=task_id (0..13), [12:8]=num_objects (1..16) |
| 0x10 / 0x14 | Input A address LSB / MSB | mode 0: input A; mode 1: object embeddings base |
| 0x1C / 0x20 | Input B address LSB / MSB | mode 0 only |
| 0x28 / 0x2C | Output C address LSB / MSB | result destination |
| 0x30 | FiLM RESULT (read-only) | {16'd0, best_logit[7:0], best_idx[7:0]} |

## 3. Memory Map (internal RAM only)

| Address | Buffer |
|---|---|
| `0x0002_0000` | TEST 1 input A — 64 bytes (INT8 values 1..64) |
| `0x0002_2000` | TEST 1 input B — 64 bytes (INT8 value 2 in every byte) |
| `0x0002_4000` | TEST 1 output C — 64 bytes |
| `0x0002_6000` | TEST 2 FiLM output — 64 bytes (logits, sorted indices, best pick) |
| `0x0002_8000` | TEST 2 object embeddings — 16 x 512 B = 8 KB |

## 4. Bare-Metal Application (`Application/.../main.c`)

**TEST 1 (mode 0, regression):** identical to the Stage 2B-style element-wise test —
CPU fills A/B, starts the accelerator, polls DONE, verifies all 64 result bytes
against an on-CPU golden model (incl. the 64×2=128→127 saturation case) and prints
`PASS`/`FAIL:<n>`.

**TEST 2 (mode 1, FiLM):** CPU copies 16 real MobileCLIP crop embeddings
(`include/film_test_vectors.h`, generated from the NumPy INT8 integer model) into
SRAM, programs task 10 / 16 objects, starts the engine, polls DONE, then verifies
**bit-exact** the 64-byte result burst *and* the direct RESULT register readback,
printing `BEST:<hex>` and `FPASS`/`FFAIL:<n>`.

Expected UART transcript: `S>` … `PASS`, then `F>`, `BEST:b0f` (best object 15,
logit 11), `FPASS`.

## 5. Verification Results

**Block level (this machine, Vivado XSim 2024.2):** `tb/accelerator_tb.sv` drives
`accelerator_core` with the exact AS1061 access pattern (narrow 32-bit accesses on
the 64-bit AXI bus, odd-word offsets on lanes [63:32]) plus AXI4 protocol
assertions. All 4 tests pass:

```
TEST 1: PASS   element-wise, saturation to +127          (62 cycles)
TEST 2: PASS   negative saturation to -128, back-to-back (62 cycles)
TEST 3: PASS   positive saturation, back-to-back         (62 cycles)
TEST 4: PASS   FiLM pipeline, bit-exact vs NumPy INT8 golden model
               36,078 cycles = 721.6 us per 16-object inference @ 50 MHz
```

Evidence: `GEN_BIT_OUT/sim_evidence/film_block_tb_result.txt`.

**Full-SoC level:** the organizers' unmodified `test_bench` with the prebuilt
firmware ROM exercises the mode-0 path end-to-end (CPU boot → register writes →
DMA bursts → sticky DONE → UART `PASS`); evidence from that run is in
`GEN_BIT_OUT/sim_evidence/` (`uart_out.vcd`, `simulation_result.txt`). The mode-0
datapath and register semantics are unchanged by the FiLM integration, so that
result remains valid. Re-running the full-SoC simulation with the updated firmware
(TEST 2) requires rebuilding the ROM `.mif` with the Linux toolchain as described
above.

## 6. Synthesis Results

Official flow (judges' licensed environment): `RUN/run.sh` → Option 2 →
`TCL/DVCon_SYN.tcl`, part `xc7k325tffg900-2`, top `Top`; utilization reports land
in `GEN_BIT_OUT/`.

Full-SoC synthesis of `xc7k325t` requires a licensed Vivado edition. For local
resource evidence, `Accelerator_Top` was synthesized **out-of-context** on
`xc7k160tffg676-2` (largest license-free Kintex-7 in the local install, same
7-series fabric). See `GEN_BIT_OUT/accelerator_ooc_utilization.rpt` and
`GEN_BIT_OUT/synthesis_notes.txt` for the measured numbers and the projection onto
the target `xc7k325t` against the challenge resource budget (SoC baseline: 55%
LUTs, 20% FFs, 15% BRAM, 10% DSP).
