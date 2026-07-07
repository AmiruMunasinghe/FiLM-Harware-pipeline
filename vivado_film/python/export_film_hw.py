"""
export_film_hw.py — Full INT8 hardware export for the FiLM reasoning accelerator.

Produces every artifact the RTL needs, plus bit-exact golden vectors:

  film_hw/
    weights_rom.hex      2696 rows x 2048 bits  — all 7 FiLM linear layers, 16x16 tiled
    requant_rom.hex       121 rows x 1152 bits  — per-channel {shift[8], M0[32], bias[32]} x 16 lanes
    text_emb_rom.hex      448 rows x  128 bits  — 14 task embeddings, common scale
    film_params.vh                              — modulation constants + layer table
    tb_obj_embeddings.hex 1024 rows x 64 bits   — DDR3 image: 16 crop embeddings
    tb_golden_*.hex                             — bit-exact expected intermediates + output words
    scales.json                                 — all scales (for CPU-side runtime use)

Quantisation contract (mirrored exactly by the RTL):
  * activations: INT8 symmetric per-tensor (zero_point = 0)
  * weights:     INT8 symmetric per-output-channel
  * bias:        INT32 at scale s_in * s_w[ch]
  * linear:      acc32 = sum(W[j,k] * x[k]) + bias[j]
                 y     = sat8( optional_relu( (acc32 * M0[j] + (1 << (shift[j]-1))) >>> shift[j] ) )
  * modulation:  acc32 = (gamma[c] * x[c] <<< BSHIFT) + beta[c] * B0
                 y     = sat8( (acc32 * M0_mod + (1 << (shift_mod-1))) >>> shift_mod )
  * objects with index >= num_objects score logit = -128
  * ranking:     sort by (logit desc, index asc)  — matches the bitonic comparator
"""

import json
import sys
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
OUT = HERE / "film_hw"
OUT.mkdir(exist_ok=True)

COCO_REPO = Path(r"C:\Users\Sasith Induwara\Documents\COCO-on-GGNN-vs-FiLM")
sys.path.insert(0, str(COCO_REPO))

CLIP_DIM, FILM_DIM = 512, 256
N_TASKS = 14
MAX_OBJ = 16
TB_TASK_ID = 9        # 0-based -> task 10 "serve wine"
RNG = np.random.default_rng(47)

TASK_PROMPTS = {
    1: "step on something to reach the top of a shelf", 2: "sit comfortably",
    3: "place flowers in something", 4: "get potatoes out of fire",
    5: "water a plant", 6: "get lemon out of tea", 7: "dig a hole",
    8: "open a bottle of beer", 9: "open a parcel", 10: "serve wine",
    11: "pour sugar", 12: "smear butter", 13: "extinguish fire", 14: "pound a carpet",
}

# ---------------------------------------------------------------- fixed point


def sat8(x):
    return np.clip(x, -128, 127)


def quantize_multiplier(m_real):
    """Return (M0, shift) with y ~= x * m_real computed as (x*M0 + 1<<(shift-1)) >> shift,
    M0 in [2^30, 2^31)."""
    if m_real <= 0.0:
        return 0, 1
    e = 0
    m = m_real
    while m < 0.5:
        m *= 2.0
        e += 1
    while m >= 1.0:
        m /= 2.0
        e -= 1
    M0 = int(round(m * (1 << 31)))
    if M0 == (1 << 31):
        M0 >>= 1
        e += -1  # m was ~1.0 -> use 2^30 with one less shift
    shift = 31 + e
    assert 1 <= shift <= 62, f"shift {shift} out of range"
    assert 0 < M0 < (1 << 31)
    return M0, shift


def requant(acc, M0, shift):
    """Bit-exact model of the RTL requantiser. acc: int64 array."""
    acc = acc.astype(np.int64)
    p = acc * np.int64(M0) + (np.int64(1) << np.int64(shift - 1))
    return (p >> np.int64(shift)).astype(np.int64)


def quant_sym(x, scale):
    return sat8(np.round(x / scale)).astype(np.int8)


# ------------------------------------------------------------------ hex utils


def write_hex_rows(path, rows_of_bytes):
    """Each row: iterable of byte values (int, may be negative). Written MSB-first
    so that byte b lands at Verilog bits [b*8 +: 8]."""
    with open(path, "w") as f:
        for row in rows_of_bytes:
            f.write("".join(f"{int(v) & 0xFF:02x}" for v in reversed(list(row))) + "\n")


def le_words64(byte_array):
    """Pack flat int8 byte array into rows of 8 bytes (one 64-bit word per row)."""
    b = np.asarray(byte_array).astype(np.int64).reshape(-1, 8)
    return b


# ----------------------------------------------------------------- load model

from models.film import FiLMScorer  # noqa: E402

film = FiLMScorer()
film.load_state_dict(torch.load(COCO_REPO / "weights" / "film_final.pth",
                                map_location="cpu"))
film.eval()
SD = {k: v.detach().numpy() for k, v in film.state_dict().items()}
print("Loaded film_final.pth:",
      sum(v.size for v in SD.values()), "parameters")

# ------------------------------------------------- gather real embedding data

def get_text_embeddings():
    """FP32 normalized text embeddings for all 14 tasks (via open_clip, falling
    back to dequantised .npy exports already in the repo)."""
    try:
        import open_clip
        model, _, _ = open_clip.create_model_and_transforms(
            "MobileCLIP-S1", pretrained="datacompdr")
        tok = open_clip.get_tokenizer("MobileCLIP-S1")
        model.eval()
        embs = []
        with torch.no_grad():
            for tid in range(1, N_TASKS + 1):
                t = tok([TASK_PROMPTS[tid]])
                f = model.encode_text(t)
                f = f / f.norm(dim=-1, keepdim=True)
                embs.append(f.squeeze(0).numpy())
        print("Text embeddings: encoded with MobileCLIP-S1")
        return np.stack(embs), model
    except Exception as e:  # offline fallback
        print(f"Text encoder unavailable ({e}); using repo .npy exports")
        embs = []
        for tid in range(1, N_TASKS + 1):
            q = np.load(HERE / "text_embeddings" / f"text_emb_task{tid}_int8.npy")
            s = np.load(HERE / "text_embeddings" / f"text_emb_task{tid}_scale.npy")
            embs.append(q.astype(np.float32) * s)
        return np.stack(embs), None


def get_crop_embeddings(clip_model):
    """Real MobileCLIP crop embeddings from the COCO repo test images via YOLOv8n.
    Falls back to random unit vectors."""
    feats = []
    try:
        assert clip_model is not None
        import open_clip
        from ultralytics import YOLO
        from PIL import Image
        _, _, pre = open_clip.create_model_and_transforms(
            "MobileCLIP-S1", pretrained="datacompdr")
        yolo = YOLO(str(COCO_REPO / "yolov8n.pt"))
        with torch.no_grad():
            for img_path in sorted((COCO_REPO / "test_images").glob("*.jpg")):
                img = Image.open(img_path).convert("RGB")
                res = yolo(img, conf=0.25, verbose=False)
                for box in res[0].boxes.xyxy.cpu().numpy():
                    x1, y1, x2, y2 = [int(v) for v in box]
                    if x2 <= x1 or y2 <= y1:
                        continue
                    crop = pre(img.crop((x1, y1, x2, y2))).unsqueeze(0)
                    f = clip_model.encode_image(crop)
                    f = f / f.norm(dim=-1, keepdim=True)
                    feats.append(f.squeeze(0).numpy())
        print(f"Crop embeddings: {len(feats)} real crops from test_images/")
    except Exception as e:
        print(f"Crop encoder unavailable ({e}); using random unit vectors")
    while len(feats) < 64:  # calibration diversity
        v = RNG.normal(size=CLIP_DIM).astype(np.float32)
        feats.append(v / np.linalg.norm(v))
    return np.stack(feats)


text_fp, clip_model = get_text_embeddings()
crops_fp = get_crop_embeddings(clip_model)

# --------------------------------------------------------- FP32 reference run

def fp32_forward(text, crops):
    """Return every intermediate of the FP32 FiLM pipeline."""
    t = torch.from_numpy(text.astype(np.float32))
    x = torch.from_numpy(crops.astype(np.float32))
    with torch.no_grad():
        g1 = torch.relu(film.film_gen.gamma_net[0](t))
        gamma = film.film_gen.gamma_net[2](g1)
        b1 = torch.relu(film.film_gen.beta_net[0](t))
        beta = film.film_gen.beta_net[2](b1)
        mod = gamma.unsqueeze(0) * x + beta.unsqueeze(0)
        h1 = torch.relu(film.scorer[0](mod))
        h2 = torch.relu(film.scorer[2](h1))
        logit = film.scorer[4](h2).squeeze(1)
    return {k: v.numpy() for k, v in dict(
        g1=g1, gamma=gamma, b1=b1, beta=beta, mod=mod,
        h1=h1, h2=h2, logit=logit).items()}


# Calibration: max |activation| over all 14 tasks x all crop embeddings
cal_max = {k: 0.0 for k in
           ["text", "x", "g1", "gamma", "b1", "beta", "mod", "h1", "h2", "logit"]}
cal_max["text"] = float(np.abs(text_fp).max())
cal_max["x"] = float(np.abs(crops_fp).max())
for ti in range(N_TASKS):
    r = fp32_forward(text_fp[ti], crops_fp)
    for k in ["g1", "gamma", "b1", "beta", "mod", "h1", "h2", "logit"]:
        cal_max[k] = max(cal_max[k], float(np.abs(r[k]).max()))

SCALE = {k: max(v, 1e-4) / 127.0 for k, v in cal_max.items()}
print("Calibrated scales:", {k: round(v, 6) for k, v in SCALE.items()})

# ----------------------------------------------------------- layer definition

LAYERS = [
    # name      W key                          b key                        s_in     s_out    relu
    ("g1", "film_gen.gamma_net.0.weight", "film_gen.gamma_net.0.bias", "text", "g1",    True),
    ("g2", "film_gen.gamma_net.2.weight", "film_gen.gamma_net.2.bias", "g1",   "gamma", False),
    ("b1", "film_gen.beta_net.0.weight",  "film_gen.beta_net.0.bias",  "text", "b1",    True),
    ("b2", "film_gen.beta_net.2.weight",  "film_gen.beta_net.2.bias",  "b1",   "beta",  False),
    ("s1", "scorer.0.weight",             "scorer.0.bias",             "mod",  "h1",    True),
    ("s2", "scorer.2.weight",             "scorer.2.bias",             "h1",   "h2",    True),
    ("s3", "scorer.4.weight",             "scorer.4.bias",             "h2",   "logit", False),
]

TILE = 16


class QLayer:
    def __init__(self, name, W, b, s_in, s_out, relu):
        out_dim, in_dim = W.shape
        pad_out = (TILE - out_dim % TILE) % TILE
        self.name, self.relu = name, relu
        self.true_out = out_dim
        self.out_dim, self.in_dim = out_dim + pad_out, in_dim
        assert in_dim % TILE == 0
        Wp = np.zeros((self.out_dim, in_dim), np.float32)
        Wp[:out_dim] = W
        bp = np.zeros(self.out_dim, np.float32)
        bp[:out_dim] = b
        self.s_w = np.maximum(np.abs(Wp).max(axis=1) / 127.0, 1e-12)
        self.Wq = quant_sym(Wp, self.s_w[:, None])
        self.s_in, self.s_out = s_in, s_out
        self.bias = np.round(bp / (s_in * self.s_w)).astype(np.int64)
        assert np.abs(self.bias).max() < 2**31
        self.M0 = np.zeros(self.out_dim, np.int64)
        self.shift = np.zeros(self.out_dim, np.int64)
        for j in range(self.out_dim):
            m = s_in * self.s_w[j] / s_out
            if j >= out_dim:
                self.M0[j], self.shift[j] = 0, 1
                self.bias[j] = 0
            else:
                self.M0[j], self.shift[j] = quantize_multiplier(m)

    def forward(self, x_q):
        """x_q int8 [in_dim] -> int8 [out_dim], bit-exact vs RTL."""
        acc = self.Wq.astype(np.int64) @ x_q.astype(np.int64) + self.bias
        assert np.abs(acc).max() < 2**31
        y = np.empty(self.out_dim, np.int64)
        for j in range(self.out_dim):
            y[j] = requant(np.array([acc[j]]), int(self.M0[j]), int(self.shift[j]))[0]
        if self.relu:
            y = np.maximum(y, 0)
        return sat8(y).astype(np.int8)

    def rom_rows(self):
        """Yield 256-byte tile rows: j_tile outer, k_tile inner."""
        for jt in range(self.out_dim // TILE):
            for kt in range(self.in_dim // TILE):
                tile = self.Wq[jt*TILE:(jt+1)*TILE, kt*TILE:(kt+1)*TILE]
                yield tile.reshape(-1)  # byte (j*16+k)

    def requant_rows(self):
        """Yield rows of 16 x 9 bytes: per lane {bias[4B LE], M0[4B LE], shift[1B]}."""
        for jt in range(self.out_dim // TILE):
            row = []
            for j in range(jt*TILE, (jt+1)*TILE):
                b, m, s = int(self.bias[j]), int(self.M0[j]), int(self.shift[j])
                row += [(b >> (8*i)) & 0xFF for i in range(4)]
                row += [(m >> (8*i)) & 0xFF for i in range(4)]
                row += [s & 0xFF]
            yield row


QL = {}
weight_rows, requant_rows, layer_table = [], [], {}
for name, wk, bk, sik, sok, relu in LAYERS:
    ql = QLayer(name, SD[wk], SD[bk], SCALE[sik], SCALE[sok], relu)
    QL[name] = ql
    layer_table[name] = dict(
        w_off=len(weight_rows), rq_off=len(requant_rows),
        out_tiles=ql.out_dim // TILE, in_tiles=ql.in_dim // TILE, relu=int(relu))
    weight_rows += list(ql.rom_rows())
    requant_rows += list(ql.requant_rows())

print(f"Weight ROM rows: {len(weight_rows)}  Requant ROM rows: {len(requant_rows)}")

# -------------------------------------------------------- modulation constants

S_GM = SCALE["gamma"] * SCALE["x"]
r_beta = SCALE["beta"] / S_GM
BSHIFT = 16
while 127 * round(r_beta * (1 << BSHIFT)) >= 2**30:
    BSHIFT -= 1
B0 = int(round(r_beta * (1 << BSHIFT)))
assert 127 * B0 < 2**30 and (127 * 127) << BSHIFT < 2**30
M0_MOD, SHIFT_MOD = quantize_multiplier(S_GM / SCALE["mod"])
SHIFT_MOD += BSHIFT
assert SHIFT_MOD <= 62


def modulate_q(gamma_q, x_q, beta_q):
    acc = (gamma_q.astype(np.int64) * x_q.astype(np.int64)) << BSHIFT
    acc = acc + beta_q.astype(np.int64) * B0
    assert np.abs(acc).max() < 2**31
    return sat8(requant(acc, M0_MOD, SHIFT_MOD)).astype(np.int8)


# --------------------------------------------------------- INT8 pipeline model

def int8_pipeline(text_q, obj_q, num_obj):
    """Bit-exact integer model of the film_engine. obj_q: [16, 512] int8."""
    g1 = QL["g1"].forward(text_q)
    gamma = QL["g2"].forward(g1)
    b1 = QL["b1"].forward(text_q)
    beta = QL["b2"].forward(b1)
    logits = np.full(MAX_OBJ, -128, np.int64)
    inter = dict(g1=g1, gamma=gamma, b1=b1, beta=beta, mod=[], h1=[], h2=[])
    for i in range(num_obj):
        mod = modulate_q(gamma, obj_q[i], beta)
        h1 = QL["s1"].forward(mod)
        h2 = QL["s2"].forward(h1[:256])
        lo = QL["s3"].forward(h2[:128])
        logits[i] = int(lo[0])
        inter["mod"].append(mod)
        inter["h1"].append(h1)
        inter["h2"].append(h2)
    order = np.lexsort((np.arange(MAX_OBJ), -logits))  # logit desc, idx asc
    return logits.astype(np.int8), order.astype(np.int64), inter


# ----------------------------------------------------------------- ROM export

# text embedding ROM: common scale, 14 x 512 bytes as 128-bit rows
text_q_all = quant_sym(text_fp, SCALE["text"])
write_hex_rows(OUT / "text_emb_rom.hex",
               text_q_all.reshape(-1, 16))
write_hex_rows(OUT / "weights_rom.hex", weight_rows)
write_hex_rows(OUT / "requant_rom.hex", requant_rows)

# ------------------------------------------------------------ TB golden vectors

obj_fp = crops_fp[:MAX_OBJ]
obj_q = quant_sym(obj_fp, SCALE["x"])
text_q = text_q_all[TB_TASK_ID]

logits, order, inter = int8_pipeline(text_q, obj_q, MAX_OBJ)
best_idx = int(order[0])
best_logit = int(logits[best_idx])
print(f"TB task {TB_TASK_ID+1} golden logits: {logits.tolist()}")
print(f"Best object: idx={best_idx} logit={best_logit}")

# DDR3 input image: 16 objects x 512 bytes = 1024 x 64-bit words
write_hex_rows(OUT / "tb_obj_embeddings.hex", le_words64(obj_q.reshape(-1)))

# expected output words (must match RTL packer)
out_bytes = np.zeros(64, np.int64)
out_bytes[0:16] = logits.astype(np.int64)                      # words 0-1
nib = 0
for s, idx in enumerate(order):                                 # word 2: nibbles
    nib |= (int(idx) & 0xF) << (4 * s)
out_bytes[16:24] = [(nib >> (8*i)) & 0xFF for i in range(8)]
out_bytes[24] = best_idx                                        # word 3
out_bytes[25] = best_logit & 0xFF
write_hex_rows(OUT / "tb_golden_output_words.hex", le_words64(out_bytes))

# intermediates for debug-level checking
write_hex_rows(OUT / "tb_golden_gamma.hex", inter["gamma"].reshape(-1, 16))
write_hex_rows(OUT / "tb_golden_beta.hex", inter["beta"].reshape(-1, 16))
write_hex_rows(OUT / "tb_golden_mod0.hex", inter["mod"][0].reshape(-1, 16))
write_hex_rows(OUT / "tb_golden_h1_0.hex", inter["h1"][0].reshape(-1, 16))

# ----------------------------------------------------------------- params .vh

with open(OUT / "film_params.vh", "w") as f:
    f.write("// AUTO-GENERATED by export_film_hw.py - do not edit\n")
    f.write(f"localparam integer FILM_B0        = {B0};\n")
    f.write(f"localparam integer FILM_BSHIFT    = {BSHIFT};\n")
    f.write(f"localparam integer FILM_M0_MOD    = {M0_MOD};\n")
    f.write(f"localparam integer FILM_SHIFT_MOD = {SHIFT_MOD};\n")
    for name, t in layer_table.items():
        up = name.upper()
        f.write(f"localparam integer LYR_{up}_WOFF = {t['w_off']};\n")
        f.write(f"localparam integer LYR_{up}_RQOFF = {t['rq_off']};\n")
        f.write(f"localparam integer LYR_{up}_OT = {t['out_tiles']};\n")
        f.write(f"localparam integer LYR_{up}_IT = {t['in_tiles']};\n")
        f.write(f"localparam integer LYR_{up}_RELU = {t['relu']};\n")
    f.write(f"localparam integer WROM_DEPTH = {len(weight_rows)};\n")
    f.write(f"localparam integer RQROM_DEPTH = {len(requant_rows)};\n")

with open(OUT / "scales.json", "w") as f:
    json.dump({"scales": SCALE, "B0": B0, "BSHIFT": BSHIFT,
               "M0_MOD": M0_MOD, "SHIFT_MOD": SHIFT_MOD,
               "layer_table": layer_table,
               "tb_task_id": TB_TASK_ID,
               "tb_best_idx": best_idx, "tb_best_logit": best_logit}, f, indent=2)

# -------------------------------------------- INT8 vs FP32 ranking agreement

print("\n=== INT8 vs FP32 ranking agreement (all 14 tasks, 16 real objects) ===")
top1_hits, spear = 0, []
for ti in range(N_TASKS):
    fp = fp32_forward(text_fp[ti], obj_fp)["logit"]
    lq, oq, _ = int8_pipeline(text_q_all[ti], obj_q, MAX_OBJ)
    fp_rank = np.argsort(np.argsort(-fp))
    q_rank = np.argsort(np.argsort(-lq.astype(np.float64)
                                   - np.arange(MAX_OBJ) * 1e-9))
    top1 = int(np.argmax(fp)) == int(oq[0])
    top1_hits += top1
    rho = np.corrcoef(fp_rank, q_rank)[0, 1]
    spear.append(rho)
    print(f"  task {ti+1:2d}: top1 {'MATCH' if top1 else 'MISS '}  "
          f"rank-corr {rho:+.3f}  fp_best={int(np.argmax(fp))} q_best={int(oq[0])}")
print(f"Top-1 agreement: {top1_hits}/{N_TASKS}   "
      f"mean rank correlation: {np.mean(spear):.3f}")
print("\nAll artifacts written to", OUT)
