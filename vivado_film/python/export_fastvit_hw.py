"""
export_fastvit_hw.py — Export a REAL MobileCLIP-S1 FastViT linear layer for the
standalone INT8 GEMM demo (vivado_film/hdl/fastvit_mac_wrapper.v).

Replaces the old export_fastvit_vectors.py flow, whose "golden" output was
defined as a slice of the input (i.e. it verified nothing). Here the weights
are taken from the actual pretrained image encoder, and the golden output is
computed with the same bit-exact integer arithmetic contract the RTL uses
(see export_film_hw.py).

Outputs (film_hw/):
  fastvit_weights_rom.hex   tiled 16x16 INT8 weight ROM
  fastvit_requant_rom.hex   per-channel {shift, M0, bias} x 16 lanes
  fastvit_stimulus.hex      input vector, 128-bit rows
  fastvit_golden.hex        expected INT8 output, 128-bit rows
  fastvit_params.vh         dimensions + ROM depths
"""

import sys
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
OUT = HERE / "film_hw"
OUT.mkdir(exist_ok=True)

RNG = np.random.default_rng(42)
TILE = 16


def sat8(x):
    return np.clip(x, -128, 127)


def quantize_multiplier(m_real):
    if m_real <= 0.0:
        return 0, 1
    e, m = 0, m_real
    while m < 0.5:
        m *= 2.0
        e += 1
    while m >= 1.0:
        m /= 2.0
        e -= 1
    M0 = int(round(m * (1 << 31)))
    if M0 == (1 << 31):
        M0 >>= 1
        e -= 1
    shift = 31 + e
    assert 1 <= shift <= 62
    return M0, shift


def requant(acc, M0, shift):
    acc = np.asarray(acc, np.int64)
    p = acc * np.int64(M0) + (np.int64(1) << np.int64(shift - 1))
    return (p >> np.int64(shift)).astype(np.int64)


def write_hex_rows(path, rows):
    with open(path, "w") as f:
        for row in rows:
            f.write("".join(f"{int(v) & 0xFF:02x}" for v in reversed(list(row))) + "\n")


# ----------------------------------------------------- find a real layer
import open_clip  # noqa: E402

model, _, _ = open_clip.create_model_and_transforms(
    "MobileCLIP-S1", pretrained="datacompdr")
sd = model.visual.state_dict()

layer_key, W, b = None, None, None
for k, v in sd.items():
    if k.endswith(".weight") and v.dim() == 2:
        o, i = v.shape
        if o % TILE == 0 and i % TILE == 0 and 256 <= i <= 1024 and 128 <= o <= 1024:
            layer_key = k
            W = v.detach().numpy()
            bk = k.replace(".weight", ".bias")
            b = sd[bk].detach().numpy() if bk in sd else np.zeros(o, np.float32)
            break
# fall back: treat a 1x1 conv (pointwise) as a linear layer
if layer_key is None:
    for k, v in sd.items():
        if k.endswith(".weight") and v.dim() == 4 and v.shape[2] == 1 and v.shape[3] == 1:
            o, i = v.shape[0], v.shape[1]
            if o % TILE == 0 and i % TILE == 0 and 256 <= i <= 1024 and 128 <= o <= 1024:
                layer_key = k
                W = v.detach().numpy().reshape(o, i)
                bk = k.replace(".weight", ".bias")
                b = sd[bk].detach().numpy() if bk in sd else np.zeros(o, np.float32)
                break

assert layer_key is not None, "no suitable FastViT layer found"
OUT_DIM, IN_DIM = W.shape
print(f"Selected FastViT layer: visual.{layer_key}  W {W.shape}")

# --------------------------------------------------------- quantise layer
s_in = 0.02                      # nominal INT8 activation scale
s_w = np.maximum(np.abs(W).max(axis=1) / 127.0, 1e-12)
Wq = sat8(np.round(W / s_w[:, None])).astype(np.int8)
bias = np.round(b / (s_in * s_w)).astype(np.int64)

# output scale from the fp32 range of the layer on random INT8-grid inputs
x_q = RNG.integers(-127, 128, size=IN_DIM).astype(np.int8)
x_fp = x_q.astype(np.float32) * s_in
y_fp = W @ x_fp + b
s_out = max(float(np.abs(y_fp).max()), 1e-4) / 127.0

M0 = np.zeros(OUT_DIM, np.int64)
shift = np.zeros(OUT_DIM, np.int64)
for j in range(OUT_DIM):
    M0[j], shift[j] = quantize_multiplier(s_in * s_w[j] / s_out)

# ------------------------------------------------------------ golden model
acc = Wq.astype(np.int64) @ x_q.astype(np.int64) + bias
assert np.abs(acc).max() < 2**31
y_q = np.empty(OUT_DIM, np.int64)
for j in range(OUT_DIM):
    y_q[j] = requant(acc[j], int(M0[j]), int(shift[j]))
y_q = sat8(y_q).astype(np.int8)

y_ref = sat8(np.round(y_fp / s_out))
agree = float(np.mean(np.abs(y_q - y_ref) <= 1))
print(f"INT8 vs FP32/quantised reference within +/-1 LSB: {agree*100:.1f}%")

# ----------------------------------------------------------------- export
w_rows = []
for jt in range(OUT_DIM // TILE):
    for kt in range(IN_DIM // TILE):
        w_rows.append(Wq[jt*TILE:(jt+1)*TILE, kt*TILE:(kt+1)*TILE].reshape(-1))
write_hex_rows(OUT / "fastvit_weights_rom.hex", w_rows)

rq_rows = []
for jt in range(OUT_DIM // TILE):
    row = []
    for j in range(jt*TILE, (jt+1)*TILE):
        bb, mm, ss = int(bias[j]), int(M0[j]), int(shift[j])
        row += [(bb >> (8*i)) & 0xFF for i in range(4)]
        row += [(mm >> (8*i)) & 0xFF for i in range(4)]
        row += [ss & 0xFF]
    rq_rows.append(row)
write_hex_rows(OUT / "fastvit_requant_rom.hex", rq_rows)

write_hex_rows(OUT / "fastvit_stimulus.hex", x_q.reshape(-1, TILE))
write_hex_rows(OUT / "fastvit_golden.hex", y_q.reshape(-1, TILE))

with open(OUT / "fastvit_params.vh", "w") as f:
    f.write("// AUTO-GENERATED by export_fastvit_hw.py - do not edit\n")
    f.write(f"// source layer: visual.{layer_key}\n")
    f.write(f"localparam integer FV_IN_TILES  = {IN_DIM // TILE};\n")
    f.write(f"localparam integer FV_OUT_TILES = {OUT_DIM // TILE};\n")
    f.write(f"localparam integer FV_WROM_DEPTH  = {len(w_rows)};\n")
    f.write(f"localparam integer FV_RQROM_DEPTH = {len(rq_rows)};\n")

print(f"IN_DIM={IN_DIM} OUT_DIM={OUT_DIM}, ROM rows={len(w_rows)}")
print("Golden INT8 output (first 16):", y_q[:16].tolist())
print("All artifacts written to", OUT)
