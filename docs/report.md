# DVCon India 2026 Stage 2B — Technical Report

## FiLM Task-Aware Reasoning Accelerator for VEGA SoC

**Team:** TensorGate (Munasinghe A.I, Ranasinghe D.P.H, Induwara M.L.A.S)
**Affiliation:** University of Moratuwa
**Date:** July 2026
**Target Platform:** VEGA Processor (AS1061, RISC-V RV64GC, 50 MHz)
**Submission:** 47

---

## 1. Introduction and Scope

Stage 2A profiling showed MobileCLIP-S1 dominating pipeline latency (~95%) with FiLM
reasoning under 1%. Stage 2B therefore delivers hardware on two complementary fronts,
both built on one shared INT8 compute datapath:

1. **A 16×16 INT8 MAC array** (256 MACs/cycle) with per-channel bias and fixed-point
   requantisation, demonstrated on a **real MobileCLIP FastViT layer** — the stage-3
   self-attention output projection (512×512, genuine pretrained weights) — addressing
   the profiled MobileCLIP bottleneck.
2. **The complete FiLM reasoning pipeline in hardware**: γ/β generator MLPs
   (512→256→512), element-wise γ·x+β modulation, the 512→256→128→1 scorer MLP, a
   14-task text-embedding BRAM cache, and a 16-entry bitonic sorting network for
   hardware object ranking — realising the FiLM modulation unit, embedding cache and
   hardware sorting proposed in Stage 1.

Everything below marked *measured* comes from Vivado xsim 2024.2 simulation of the
synthesizable RTL; every compute result is compared **bit-exactly** against a NumPy
integer reference model generated from the trained PyTorch weights
(`film_final.pth`, 690,177 parameters, 0.3015 mAP@0.5 on COCO-Tasks).

### Quantisation methodology and accuracy

The FiLM model is quantised symmetrically to INT8 (per-tensor activation scales,
per-output-channel weight scales, INT32 biases, TFLite-style `M0/shift` fixed-point
requantisation). Activation scales are calibrated on real MobileCLIP crop embeddings
extracted from the repository's test images via YOLOv8n. Ranking agreement of the
INT8 integer pipeline against the FP32 PyTorch model across all 14 COCO-Tasks with
16 real detected objects:

- **Top-1 agreement: 13/14 tasks**
- **Mean rank correlation: 0.992**

---

## 2. Block Diagram of the Design (Deliverable 6a)

### System-Level Architecture

```
                 VEGA SoC (AS1061 RISC-V RV64GC @ 50 MHz)
                 ========================================
                           |
                      AXI4 Bus (64-bit, 12-bit ID)
                           |
      +--------------------+----------------------+
      |                                           |
 AXI4 Slave (0x20060000)                     AXI4 Master (DDR3)
      |                                           |
 Register File <---> Controller FSM         +-----+---------+
  mode / task_id /        |                 |               |
  num_objects / result    |            DMA Read        DMA Write
      |          +--------+--------+    (mode 0)       (both modes)
      |          |                 |        |               |
      |     Compute Engine    FiLM Engine --+-- film_dma_fetch
      |     (mode 0: 8x INT8  (mode 1)      |   (8-burst object
      |      elementwise)         |         |    embedding reads)
      |                           |
      |            +--------------+-----------------+
      |            |              |                 |
      |      16x16 INT8      film_requant     bitonic_sorter16
      |      MAC array       (bias + M0/shift (16 entries,
      |      (256 MACs/cyc)   + ReLU + sat8)   10 cycles)
      |            |
      |     Weight ROM 690 KB  +  Text-Embedding BRAM 7 KB (14 tasks)
```

### Module Hierarchy

```
accelerator_top
├── axi_slave          — AXI4 slave for CPU register access (0x20060000)
├── register_file      — Control/status/address/mode/task/result registers
├── controller_fsm     — Pipeline sequencer (FiLM mode skips READ_MEMORY)
├── dma_read_engine    — Dual-buffer burst reader (mode 0)
├── compute_engine     — 8-wide INT8 element-wise multiply (mode 0)
├── film_engine        — FiLM reasoning FSM (7 linear layers + modulation)
│   ├── film_mac_array   — 16 lanes x 16 INT8 MACs, INT32 accumulators
│   ├── film_requant     — (acc+bias)*M0 >> shift, ReLU, saturation
│   └── bitonic_sorter16 — descending sort of {logit, index} in 10 cycles
├── film_dma_fetch     — 8-burst (512 B) object embedding fetcher
├── dma_write_engine   — Burst-buffered result writer with backpressure
└── axi_master         — AXI4 master for DDR3 burst transfers (INCR)
```

### Register Map (Base: 0x20060000)

| Offset | Name           | Bits   | Access | Description                              |
|--------|----------------|--------|--------|------------------------------------------|
| 0x00   | CTRL/STATUS    | [0]    | R/W    | START — triggers accelerator             |
|        |                | [1]    | RO     | BUSY                                     |
|        |                | [2]    | RO     | DONE — sticky, cleared on next START     |
| 0x04   | MODE           | [1:0]  | R/W    | 0 = element-wise multiply, 1 = FiLM      |
| 0x08   | FILM_CFG       | [3:0]  | R/W    | task_id (0..13)                          |
|        |                | [12:8] | R/W    | num_objects (1..16)                      |
| 0x10   | IN_A_ADDR_LSB  | [31:0] | R/W    | Input A / object-embedding base (lower)  |
| 0x14   | IN_A_ADDR_MSB  | [31:0] | R/W    | Input A address (upper 32 bits)          |
| 0x1C   | IN_B_ADDR_LSB  | [31:0] | R/W    | Input B address (lower, mode 0 only)     |
| 0x20   | IN_B_ADDR_MSB  | [31:0] | R/W    | Input B address (upper 32 bits)          |
| 0x28   | OUT_ADDR_LSB   | [31:0] | R/W    | Output DDR3 address (lower 32 bits)      |
| 0x2C   | OUT_ADDR_MSB   | [31:0] | R/W    | Output DDR3 address (upper 32 bits)      |
| 0x30   | RESULT         | [7:0]  | RO     | Best object index (FiLM mode)            |
|        |                | [15:8] | RO     | Best logit, INT8 (FiLM mode)             |

### FiLM Mode DDR3 Output Burst (8 × 64-bit at OUT_ADDR)

| Word | Content                                                       |
|------|---------------------------------------------------------------|
| 0–1  | 16 INT8 logits (object *i* at byte *i*; absent objects −128)  |
| 2    | Full ranking: nibble *s* = object index of rank *s*           |
| 3    | [7:0] best index, [15:8] best logit                           |
| 4–7  | Reserved (zero)                                               |

---

## 3. Simulation Setup (Deliverable 6b)

```
+------------------------------------------------------------+
|                 Testbench (accelerator_tb.sv)               |
|                                                             |
|  +------------------+    +------------------------------+  |
|  |    CPU BFM       |    |   DDR3 Memory Model          |  |
|  | (AXI4 write/read |    |  (4096 x 64-bit behavioural  |  |
|  |  tasks in SV)    |    |   array, 32 KB)              |  |
|  +--------+---------+    +---------------+--------------+  |
|           |                              |                 |
|      AXI4 Slave                     AXI4 Master            |
|           |                              |                 |
|  +--------+------------------------------+--------------+  |
|  |                accelerator_top (DUT)                  |  |
|  +--------------------------------------------------------+ |
|                                                             |
|  Golden data:  vivado_film/python/film_hw/*.hex             |
|   - 16 real MobileCLIP crop embeddings (task 10 test)      |
|   - bit-exact NumPy INT8 reference output words            |
|  Clock: 50 MHz   Reset: active-low   Watchdog: 3 ms        |
+------------------------------------------------------------+
```

The FiLM weight ROM (690 KB), requantisation parameter ROM and 14-task text-embedding
BRAM are initialised from hex generated by `export_film_hw.py`, which also emits the
DDR3 test image (16 × 512-byte real crop embeddings) and the golden output words
computed by the bit-exact integer reference model.

---

## 4. RTL Module Summary (Deliverable 6c)

### Legacy data-movement scaffold (verified in the original Stage 2B drop)

- **accelerator_top.v** — top-level; adds FiLM engine, fetcher, and read-port muxing.
- **axi_slave.v** (176 lines) — AXI4 slave, independent AW/W/B and AR/R FSMs.
- **register_file.v** — MMIO registers incl. MODE, FILM_CFG, RESULT; sticky DONE.
- **controller_fsm.v** — sequencer; in FiLM mode skips READ_MEMORY (the engine
  fetches objects itself) and waits on `film_done`.
- **dma_read_engine.v / dma_write_engine.v / axi_master.v** — unchanged burst DMA
  with ready/valid backpressure.
- **compute_engine.v** — 8-wide INT8 element-wise multiply (mode 0, regression-tested).

### New FiLM compute subsystem

- **film_mac_array.v** — 16 output lanes × 16-element INT8 dot product per cycle
  (256 MACs/cycle) into INT32 accumulators; weight/activation layout matches the
  tiled ROM format emitted by the export script.
- **film_requant.v** — bit-exact fixed-point requantiser:
  `q = sat8(relu?((acc + bias) · M0 + 2^(shift−1)) >>> shift)`; shared by all
  linear layers and the modulator.
- **film_engine.v** — master FSM: loads the task embedding from BRAM, runs the four
  generator layers, then per object: DMA-fetch (512 B), γ·x+β modulation (with the
  β-alignment constant B0 and combined shift generated offline), three scorer
  layers, logit capture; finally bitonic sort and an 8-word result emission that
  reuses the existing dma_write_engine unchanged.
- **bitonic_sorter16.v** — Batcher bitonic network, one compare-exchange layer per
  cycle; full descending sort of 16 {logit, index} pairs in **10 cycles**. Rank key
  `{logit ⊕ 0x80, ~index}` gives a unique total order reproduced by the golden model.
- **film_dma_fetch.v** — issues 8 consecutive 8-beat INCR bursts per object through
  the single-burst AXI master read port.

### Standalone FastViT GEMM demo (vivado_film/hdl)

- **fastvit_mac_wrapper.v** — the same MAC-array + requant datapath sequenced as a
  512×512 GEMM over the **real pretrained weights** of MobileCLIP-S1
  `visual.trunk.stages.3.blocks.0.token_mixer.proj` (stage-3 attention projection).
  Replaces the earlier pass-through placeholder.
- **tb_fastvit.sv** — streams an INT8 stimulus vector and checks all 512 outputs
  bit-exactly against the NumPy golden model (which is a genuine GEMM + bias +
  requantisation, not an input copy).

### RTL Statistics

| Metric              | Value                                   |
|---------------------|-----------------------------------------|
| RTL modules         | 13 synthesizable (8 legacy + 5 FiLM)    |
| On-chip weight ROM  | 690 KB (all 7 FiLM linear layers)       |
| Text-embedding BRAM | 7 KB (14 tasks × 512 INT8)              |
| Compute throughput  | 256 INT8 MACs/cycle = 12.8 GMAC/s @ 50 MHz |
| Language            | Verilog (design), SystemVerilog (TB)    |

---

## 5. Simulation Results (Deliverable 6d)

**Simulator:** Xilinx Vivado xsim 2024.2, Windows 11.

### Test suite (accelerator_tb.sv) — all measured

| Test | Scenario | Result |
|------|----------|--------|
| 1 | Element-wise multiply, sequential × constant (mode 0) | PASS, 62 cycles |
| 2 | Negative saturation −128×2 (back-to-back) | PASS, 62 cycles |
| 3 | Positive saturation 127×127 (back-to-back) | PASS, 62 cycles |
| 4 | **Full FiLM inference**, task 10 ("serve wine"), 16 real crop embeddings | **PASS, 36,078 cycles (721.6 µs)** |

### Test 4 detail — bit-exact FiLM pipeline

All eight DDR3 output words matched the NumPy integer golden model exactly:

```
word[0] 0xdb06e5a4c9c3bc0a  OK      (logits, objects 0-7)
word[1] 0x0bbcbbeafffac6e3  OK      (logits, objects 8-15)
word[2] 0x4de1293785cab60f  OK      (bitonic ranking, nibble per rank)
word[3] 0x0000000000000b0f  OK      (best = object 15, logit +11)
word[4..7] 0x0                OK
RESULT reg: best object index 15, logit 11  OK
```

The winning object (index 15, logit +11) is the same object the FP32 PyTorch
pipeline selects for the "serve wine" task on these detections.

### Standalone FastViT GEMM (tb_fastvit.sv)

512×512 INT8 GEMM over real MobileCLIP weights — **measured**: all 512 outputs
bit-exact vs the NumPy golden model; **1,666 cycles (33.3 µs)** for 262,144 MACs =
**157 MACs/cycle sustained** including vector load and requantisation overhead.

### Verified AXI4 behaviour

- 5 SVA protocol assertions (VALID stability, WLAST presence) — no violations
- Back-to-back operations without reset across modes 0 and 1
- Sticky DONE observed by polling CPU in every test

---

## 6. Current Status (Deliverable 6e)

### Completed and verified (xsim, bit-exact)

- Full FiLM reasoning pipeline in hardware (mode 1): text-embedding BRAM lookup,
  γ/β generator MLPs, per-object DMA fetch + FiLM modulation + scorer MLP,
  bitonic ranking, DDR3 result write-back, RESULT register readback
- Shared 256-MAC/cycle INT8 datapath with per-channel requantisation
- Standalone GEMM engine on a real MobileCLIP FastViT layer
- INT8 quantisation flow with calibration on real crop embeddings:
  13/14 top-1 agreement, 0.992 mean rank correlation vs FP32
- Legacy element-wise engine regression (mode 0)
- Out-of-context synthesis for Kintex-7 — timing met at 50 MHz (see §7)

### Honest accounting of earlier placeholders (now replaced)

The previous drop of `vivado_film/hdl` contained a placeholder systolic module
(constant output, mocked latency) and a testbench whose "golden" data was defined
as a slice of the input. Both have been replaced with real, bit-exact compute; the
export scripts now also emit biases and quantisation scales, which the earlier
weight export omitted.

### Remaining work (Stage 3)

- Integration with the physical VEGA SoC AXI interconnect and on-board bring-up
- YOLOv8n backbone acceleration path (feature projection) per the Stage 1 proposal
- Batch/pipelined multi-frame operation; interrupt line instead of polling
- On-hardware power measurement

---

## 7. Acceleration Achieved (Deliverable 6f)

### Measured hardware performance (xsim)

| Metric | Value |
|--------|-------|
| FiLM inference (16 objects, incl. all DMA) | **36,078 cycles = 721.6 µs @ 50 MHz** |
| Throughput | ~1,386 task-conditioned inferences/s |
| Total INT8 MACs per inference | 3,155,968 |
| Sustained MAC rate | ~87 MACs/cycle (peak 256) |
| Bitonic sort of 16 candidates | 10 cycles (measured) |
| Element-wise engine (mode 0) | 62 cycles / 64 INT8 products |

### Software baseline (AS1061 RISC-V @ 50 MHz, analytical estimate)

The FiLM inference executes ~3.16 M INT8 MACs plus requantisation. On a scalar
RV64GC in-order core at 50 MHz, assuming an optimistic 4 cycles per
multiply-accumulate (load, multiply, accumulate, address update — no SIMD):

- ≈ 12.6 M cycles ≈ **252 ms** per 16-object inference
- Even at a (unrealistic) 1 cycle/MAC bound: ≈ 63 ms

### Speedup

| Baseline assumption | CPU time | HW time (measured) | Speedup |
|---------------------|----------|--------------------|---------|
| 4 cycles/MAC (realistic scalar) | ~252 ms | 0.72 ms | **~350×** |
| 1 cycle/MAC (theoretical floor) | ~63 ms  | 0.72 ms | ~87×    |

In addition, the text-embedding BRAM cache removes the MobileCLIP text encoder
(~12 ms on GPU in Stage 1 profiling) from the inference path entirely, and the
CPU is only involved for ~6 register writes and a status poll per frame.

*The 36,078-cycle hardware latency is a measured simulation result. CPU baselines
are analytical estimates pending on-board characterisation against the real AS1061.*

### Synthesis results (out-of-context, Vivado 2024.2, 50 MHz constraint)

Target: xc7k160tffg676-2 (the Genesys-2's xc7k325t device files are not installed
locally; both share the same LUT6/DSP48E1/BRAM36 fabric).

| Resource | Used | % of xc7k160t | % of xc7k325t (Genesys-2) |
|----------|------|---------------|----------------------------|
| Slice LUTs | 25,935 | 25.6% | 12.7% |
| Slice Registers | 4,756 | 2.3% | 1.2% |
| Block RAM tiles | 244.5 | 75.2% | 55.0% |
| DSP48E1 | 5 | 0.8% | 0.6% |

- **Timing:** WNS = +1.482 ns at 20 ns period — timing met, Fmax ≈ 54 MHz
- **Power (vectorless):** 0.597 W total (0.471 W dynamic + 0.126 W static) —
  well within the sub-5 W proposal target
- BRAM is dominated by the 690 KB weight ROM; the MAC array maps to LUT fabric,
  leaving essentially all DSPs free for the Stage-3 YOLO backbone accelerator
- Full reports: `vivado_film/synth_ooc/{utilization,timing,power}.rpt`

---

## 8. Reproducing the Results

```bash
# 1. Quantise + export ROMs and golden vectors (needs torch, open_clip, ultralytics)
cd vivado_film/python
python export_film_hw.py       # FiLM pipeline (also prints agreement study)
python export_fastvit_hw.py    # real FastViT layer for the GEMM demo

# 2. Full accelerator simulation (4 tests incl. bit-exact FiLM inference)
cd ../../scripts
run_sim.bat                    # or: make -f Makefile.vivado simulate

# 3. Standalone FastViT GEMM simulation
cd ../vivado_film/sim
run_fastvit_sim.bat

# 4. Out-of-context synthesis (Genesys-2, xc7k325tffg900-2)
cd ..
run_synth.bat                  # reports in synth_ooc/
```

---

## 9. References

1. J. Sawatzky et al., "What Object Should I Use? — Task Driven Object Detection," *Proc. IEEE/CVF CVPR*, 2019.
2. P. Vasu et al., "MobileCLIP: Fast Image-Text Models through Multi-Modal Reinforced Training," *Proc. IEEE/CVF CVPR*, 2024.
3. E. Perez et al., "FiLM: Visual Reasoning with a General Conditioning Layer," *Proc. AAAI*, vol. 32, no. 1, 2018.
4. G. Jocher, A. Chaurasia, and J. Qiu, "Ultralytics YOLOv8," v8.0, 2023. https://github.com/ultralytics/ultralytics
5. B. Jacob et al., "Quantization and Training of Neural Networks for Efficient Integer-Arithmetic-Only Inference," *Proc. IEEE/CVF CVPR*, 2018.
6. K. Batcher, "Sorting Networks and Their Applications," *Proc. AFIPS Spring Joint Computer Conf.*, 1968.
