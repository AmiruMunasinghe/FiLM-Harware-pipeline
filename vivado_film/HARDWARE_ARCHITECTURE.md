# Hardware Architecture — Kintex-7 Acceleration Demonstration

This document maps the DVCon proposal (`COCO-on-GGNN-vs-FiLM/dvcon_proposal.md`)
to synthesizable RTL and shows that the accelerator architecture **fits the
Xilinx Kintex-7 XC7K325T (Genesys-2) and closes timing**.

> Scope: this stage demonstrates that the custom hardware blocks are real,
> synthesizable, and map efficiently to the target device. It is **not** a
> full end-to-end pipeline — requantisation, BRAM weight streaming, and AXI/
> VEGA control are Stage-3 integration work.

## Proposal → RTL mapping

The proposal's hardware contribution is three custom blocks layered on the
senior team's 16×16 INT8 systolic array IP. Each now has real RTL:

| Proposal element | RTL module | What it does |
|---|---|---|
| 16×16 INT8 systolic array (YOLO backbone GEMM) | `hdl/systolic_array_int8.v` | NxN PE grid, signed INT8 MAC, INT32 accumulate; infers 1 DSP48E1/PE |
| Power-of-2 FiLM modulation (Opt. 5, ~0 DSP) | `hdl/film_modulation_pow2.v` | `y = (x << g) + β` via barrel shift — no DSP |
| Hardware NMS via bitonic sort (Opt. 9) | `hdl/bitonic_sort16.v` + `hdl/bitonic_substage.v` | 16 boxes, 10-layer pipelined sort, top-1 winner |
| Integrated accelerator | `hdl/tc_accel_top.v` | instantiates all three for aggregate util/timing |

> Note on alignment: the proposal **removes** MobileCLIP via YOLO feature
> projection (Opt. 1) rather than accelerating it. These modules therefore
> replace the earlier "accelerate FastViT self-attention" placeholders, which
> contradicted the proposal and contained no real compute.

## Why this maps well to the XC7K325T

Device budget (XC7K325T-2): **840 DSP48E1, 203,800 LUT, 407,600 FF, 445 BRAM36**.

| Block | Dominant resource | Estimate | Notes |
|---|---|---|---|
| 16×16 systolic array | DSP48E1 | ~256 DSP (30%) | one signed 8×8 MAC per PE |
| FiLM modulation (16 lanes) | LUT | small, **0 DSP** | power-of-2 → shifts only |
| Bitonic sort (16×20-bit) | LUT/FF | small | 10 compare-exchange layers |

256 of 840 DSPs leaves comfortable headroom for the mixed-precision (INT4
deep-layer) backbone described in the proposal — consistent with its projected
~250-DSP (30%) budget.

## How to reproduce the numbers

Out-of-context synthesis + place-and-route (produces utilisation + Fmax):

```cmd
cd vivado_film
vivado -mode batch -source synth_ooc.tcl
```

Reports are written to `vivado_film/reports/`:
- `post_route_util.rpt`   — LUT / FF / DSP / BRAM utilisation
- `post_route_timing.rpt` — WNS / Fmax at the 100 MHz target

The console prints a summary (target period, WNS, achieved Fmax). To find true
Fmax, tighten `create_clock -period` in `constraints/tc_accel.xdc` and re-run.

## Functional verification (self-checking, computed golden)

Unlike the earlier echo-based testbench (whose golden vectors were rigged to
match the stub), each block is checked against an independently computed
reference:

```cmd
cd vivado_film/sim
run_arch_sims.bat
```

| Testbench | Checks |
|---|---|
| `tb_systolic_array.sv` | every PE holds `acc == K·a·b` after K MAC cycles |
| `tb_film_modulation.sv` | every lane equals `(x<<g)+β` (incl. negative exponents) |
| `tb_bitonic_sort.sv` | output ascending by score; element 15 = global max |

Each prints `[PASS]`/`[FAIL]`.
