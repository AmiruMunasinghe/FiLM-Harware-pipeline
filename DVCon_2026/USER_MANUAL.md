# FiLM Reasoning Accelerator — User Manual

**DVCon India 2026 Design & Verification Challenge — VEGA AS1061 SoC accelerator**

This manual explains how to use, simulate, and synthesize the FiLM
task-conditioned reasoning accelerator integrated into the official DVCon_2026
VEGA SoC framework. For the submission overview see
[ACCELERATOR_README.md](ACCELERATOR_README.md); for design internals see
`docs/IMPLEMENTATION_NOTES.md` in the repository root.

---

## 1. What the accelerator does

The accelerator has two compute modes, selected by the MODE register:

**Mode 0 — INT8 element-wise multiply (legacy / regression).**
Reads two 64-byte INT8 buffers from SoC-internal RAM over its AXI4 master,
multiplies them element-wise with signed saturation to [-128, 127], and writes
the 64-byte result back. This is the Stage 2B datapath, kept unchanged so the
official example-style test still runs.

**Mode 1 — FiLM task-conditioned reasoning pipeline.**
Runs a complete multi-layer INT8 inference in hardware:

```
  gamma = W_g2 @ relu(W_g1 @ t + b_g1) + b_g2      (512 -> 256 -> 512)
  beta  = W_b2 @ relu(W_b1 @ t + b_b1) + b_b2      (512 -> 256 -> 512)
  for each object i (DMA-fetched, 512 B each):
      m_i   = requant(gamma * x_i + beta)           (feature-wise modulation)
      h1    = relu(W_s1 @ m_i + b_s1)               (512 -> 256)
      h2    = relu(W_s2 @ h1  + b_s2)               (256 -> 128)
      logit = W_s3 @ h2 + b_s3                      (128 -> 1)
  bitonic sort of all logits; best object emitted
```

The task text embedding `t` comes from an on-chip 14-task cache, so no text
encoder runs at inference time. All weights (~690 KB) are in on-chip ROM.
One 16-object inference takes 36,078 cycles = **721.6 µs at 50 MHz**
(measured in simulation), using 256 INT8 MACs/cycle.

All data buffers live in the **SoC-internal 128 KB RAM** (`0x0002_0000` –
`0x0003_FFFF`). DDR3 is not used.

## 2. Register interface

Base address: `0x2004_0000` (official VEGA SoC accelerator slot).
All registers are 32-bit; the AXI4 slave handles the CPU's narrow 32-bit
accesses on the 64-bit bus (odd word offsets on byte lanes [63:32]).

| Offset | Name | Access | Description |
|---|---|---|---|
| 0x00 | CTRL/STATUS | R/W | [0]=START (write 1, auto-clears), [1]=DONE (read, sticky, cleared by next START), [2]=BUSY (read) |
| 0x04 | MODE | R/W | [1:0]: 0 = element-wise, 1 = FiLM |
| 0x08 | FILM_CFG | R/W | [3:0] task_id (0..13), [12:8] num_objects (1..16) |
| 0x10 | ADDR_A_LSB | R/W | Input A address low 32 bits (mode 1: object embeddings base) |
| 0x14 | ADDR_A_MSB | R/W | Input A address high 32 bits |
| 0x1C | ADDR_B_LSB | R/W | Input B address low 32 bits (mode 0 only) |
| 0x20 | ADDR_B_MSB | R/W | Input B address high 32 bits |
| 0x28 | ADDR_C_LSB | R/W | Output address low 32 bits |
| 0x2C | ADDR_C_MSB | R/W | Output address high 32 bits |
| 0x30 | RESULT | R | {16'd0, best_logit[7:0], best_idx[7:0]} — valid after DONE in mode 1 |

### Programming sequence — mode 0 (element-wise)

```c
#define REG32(a) (*(volatile unsigned int *)(a))
REG32(0x20040010) = A_ADDR;  REG32(0x20040014) = 0;   // input A
REG32(0x2004001c) = B_ADDR;  REG32(0x20040020) = 0;   // input B
REG32(0x20040028) = C_ADDR;  REG32(0x2004002c) = 0;   // output C
REG32(0x20040000) = 0x1;                              // START
while ((REG32(0x20040000) & 0x2) != 0x2) ;            // poll sticky DONE
/* 64 result bytes now at C_ADDR */
```

### Programming sequence — mode 1 (FiLM)

```c
/* place N x 512-byte INT8 object embeddings contiguously at OBJ_ADDR */
REG32(0x20040004) = 0x1;                              // MODE = FiLM
REG32(0x20040008) = (num_objects << 8) | task_id;     // FILM_CFG
REG32(0x20040010) = OBJ_ADDR;  REG32(0x20040014) = 0; // embeddings base
REG32(0x20040028) = OUT_ADDR;  REG32(0x2004002c) = 0; // output base
REG32(0x20040000) = 0x1;                              // START
while ((REG32(0x20040000) & 0x2) != 0x2) ;            // poll sticky DONE
best = REG32(0x20040030);   /* [7:0]=best object index, [15:8]=its logit */
```

Remember to flush the D-cache (`csrw 0x5c8,1; csrw 0x5c0,1`) after preparing
input buffers and before reading results, as in the provided firmware.

### Mode 1 output burst (64 bytes at OUT_ADDR)

| Word | Content |
|---|---|
| 0 | logits[7..0] (one signed INT8 per byte, absent objects = -128) |
| 1 | logits[15..8] |
| 2 | sorted object indices (best first, 4 bits per entry packed 16x) |
| 3 | {48'd0, best_logit[7:0], best_idx[7:0]} |
| 4–7 | reserved (zero) |

## 3. Memory layout used by the self-test firmware

| Address | Buffer |
|---|---|
| `0x0002_0000` | TEST 1 input A (64 B) |
| `0x0002_2000` | TEST 1 input B (64 B) |
| `0x0002_4000` | TEST 1 output C (64 B) |
| `0x0002_6000` | TEST 2 FiLM output burst (64 B) |
| `0x0002_8000` | TEST 2 object embeddings (16 × 512 B = 8 KB) |

## 4. Running the official flows

Everything runs through the organizers' standard flow (Linux):

```
cd RUN
chmod +x run.sh        # once, after extracting the archive
./run.sh
```

- **Simulation:** Option 1 → 1 (Vivado) or 2 (QuestaSim). The prebuilt
  `RUN/rom_32KB_axi.mif` contains both self-tests; expected UART output:

  ```
  S>
  C0:8060402
  C15:7f7e7c7a
  PASS          <- element-wise test verdict
  F>
  BEST:b0f      <- best object 15, logit 11
  FPASS         <- FiLM test verdict (bit-exact vs golden model)
  ```

  UART: 115740 baud (50 MHz / 16 / divisor 27), 8N1. TEST 1 completes by
  ~2 ms of simulated time; the FiLM verdict prints by ~5.2 ms
  (`run 6 ms` covers everything).

- **Synthesis:** Option 2 → 1 (Synthesis Only). Reports land in `GEN_BIT_OUT/`.

> **Important (per organizers):** only `rom_32KB_axi.mif` is replaced in this
> package (in `RUN/` and `DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/`). The `.coe`
> files are untouched — they are regenerated during evaluation.

> **Note for manual/scripted simulation:** the ROM contents must come from the
> project's regenerated behavioral model, which reads `rom_32KB_axi.mif` at
> simulation start. `rom_32KB_axi_sim_netlist.v` has the ROM image baked into
> BRAM INIT parameters from IP-generation time and will silently ignore a
> swapped mif — do not use it to simulate a new firmware image.

## 5. Rebuilding the firmware (optional)

The prebuilt `.mif` already contains both tests. To rebuild from source
(requires the Linux x86-64 `toolchain-bare/` from the original DVCon_2026
distribution):

```
cd Application
./sim_app_compile_and_mif.sh
# output: dummy_firmware_accelarator_64_64_matrix_20000/build/accelarator_test.hex.mif
cp .../build/accelarator_test.hex.mif ../RUN/rom_32KB_axi.mif
cp .../build/accelarator_test.hex.mif ../DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi/rom_32KB_axi.mif
```

The FiLM test vectors are in `include/film_test_vectors.h` (generated from the
NumPy INT8 golden model). They are `const` and live in `.rodata`, which the
boot-image flow retains; after a rebuild you can confirm with
`riscv64-unknown-elf-objdump -h build/accelarator_test | grep rodata`.

## 6. Block-level verification (repository)

The repository also carries a standalone testbench that drives
`accelerator_core` with the exact AS1061 bus behavior plus AXI4 protocol
assertions (`tb/accelerator_tb.sv`, vectors in `tb/film_vectors/`):

```
cd scripts
make -f Makefile.vivado    # or Makefile.questa
```

All 4 tests pass, with the FiLM output bit-exact against the NumPy INT8
integer model.

## 7. Resource usage (out-of-context, Vivado 2024.2)

Measured on xc7k160tffg676-2 (same 7-series fabric as the target), timing met
at 50 MHz (WNS +1.31 ns, no failing endpoints):

| Resource | Used | ≈ % of target xc7k325t | SoC baseline | Total |
|---|---|---|---|---|
| Slice LUTs | 25,979 | ~12.7% | 55% | ~68% |
| Slice Registers | 4,838 | ~1.2% | 20% | ~21% |
| Block RAM tiles | 244.5 | ~54.9% | 15% | ~70% |
| DSP48E1 | 5 | ~0.6% | 10% | ~11% |

Reports: `GEN_BIT_OUT/accelerator_ooc_utilization.rpt`,
`GEN_BIT_OUT/accelerator_ooc_timing.rpt`, notes in
`GEN_BIT_OUT/synthesis_notes.txt`.

## 8. Retraining / regenerating the model (advanced)

Weights, requant parameters, task embeddings, and test vectors are generated
by `vivado_film/python/export_film_hw.py` in the repository. After retraining:

1. Regenerate the hex images with the export script.
2. Regenerate the embedded ROM includes (`film_wrom_init.vh`,
   `film_rqrom_init.vh`, `film_trom_init.vh`) — each line is
   `mem[i] = <width>'h<hexrow>;` matching the hex files row-for-row.
3. Regenerate `include/film_test_vectors.h` for the firmware self-test.
4. Re-run the block testbench and the full-SoC simulation.
