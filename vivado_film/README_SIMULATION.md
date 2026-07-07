# Stage 2B: FiLM Hardware Export, GEMM Demo & Synthesis

This directory contains the Python quantisation/export flow, the standalone
FastViT INT8 GEMM demo, and the synthesis scripts. The main accelerator RTL and
its full-system testbench live in `../rtl` and `../tb` (see `../scripts/run_sim.bat`).

## Contents

1. **FiLM Reasoning in Hardware** — the full FiLM pipeline (γ/β generator MLPs,
   modulation, scorer MLP, bitonic ranking) runs in the accelerator's mode 1,
   built on a 16×16 INT8 MAC array (256 MACs/cycle). Weights live in on-chip ROM
   (~690 KB); the 14 task text embeddings live in a 7 KB BRAM cache.
2. **MobileCLIP FastViT GEMM demo** (`hdl/fastvit_mac_wrapper.v`) — the same MAC
   datapath sequenced as a 512×512 GEMM over the **real pretrained weights** of
   `visual.trunk.stages.3.blocks.0.token_mixer.proj` (stage-3 self-attention
   projection). Measured: 1,666 cycles for 262,144 MACs, bit-exact vs NumPy.

## Flow

### Step 1: Quantise + export (needs torch, open_clip, ultralytics)

```bash
cd python
python export_film_hw.py       # FiLM ROMs, requant params, golden vectors,
                               # INT8-vs-FP32 agreement study (13/14 top-1)
python export_fastvit_hw.py    # real FastViT layer for the GEMM demo
```

All artifacts land in `python/film_hw/`: tiled weight ROM hex, per-channel
{bias, M0, shift} requantisation ROM, common-scale text embeddings,
`film_params.vh`, and bit-exact golden vectors (DDR3 image + expected output).

### Step 2: Simulations

```cmd
..\scripts\run_sim.bat        REM full accelerator: 4 tests incl. FiLM bit-exact
sim\run_fastvit_sim.bat       REM standalone FastViT GEMM engine
```

### Step 3: Out-of-context synthesis (Kintex-7)

```cmd
run_synth.bat                 REM reports in synth_ooc/
```

Note: the Genesys-2's xc7k325tffg900-2 device files are not installed in this
Vivado; synthesis targets xc7k160tffg676-2 (same LUT6/DSP48E1/BRAM36 fabric).

## Quantisation contract (mirrored bit-for-bit in RTL)

- Activations: INT8 symmetric per-tensor; weights: INT8 symmetric per-channel
- Bias: INT32 at scale `s_in * s_w[ch]`
- Requantisation: `q = sat8(relu?((acc + bias) * M0 + 1<<(shift-1)) >>> shift)`
- FiLM modulation: `acc = (gamma*x << BSHIFT) + beta*B0`, then requantise
  (`B0`, `BSHIFT` computed offline, emitted into `film_params.vh`)
- Ranking: sort by (logit desc, index asc) — matches the bitonic comparator
