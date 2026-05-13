import open_clip
import torch
import numpy as np
import os

print("Loading MobileCLIP-S1 Text Encoder...")
model, _, _ = open_clip.create_model_and_transforms("MobileCLIP-S1", pretrained="datacompdr")
tokenizer = open_clip.get_tokenizer("MobileCLIP-S1")
model.eval()

# 14 Object affordance tasks based on the dataset
TASK_PROMPTS = {
    1: "step on something to reach the top of a shelf",
    2: "sit comfortably",
    3: "place a cup",
    4: "lie down",
    5: "hit something",
    6: "cut something",
    7: "contain liquid",
    8: "carry things",
    9: "throw something",
    10: "paint a surface",
    11: "clean a surface",
    12: "illuminate a dark room",
    13: "support a heavy object",
    14: "roll on the floor",
}

embeddings = {}
print("Computing FP32 embeddings...")
with torch.no_grad():
    for tid, prompt in TASK_PROMPTS.items():
        t = tokenizer([prompt])
        f = model.encode_text(t)
        f = f / f.norm(dim=-1, keepdim=True)
        embeddings[tid] = f.squeeze(0).numpy()  # [512] float32

print("Quantizing and saving to INT8...")
os.makedirs("text_embeddings", exist_ok=True)

# Quantize: INT8 per-vector
for tid, emb in embeddings.items():
    scale = np.max(np.abs(emb)) / 127.0
    emb_int8 = np.clip(np.round(emb / scale), -128, 127).astype(np.int8)
    
    np.save(f"text_embeddings/text_emb_task{tid}_int8.npy", emb_int8)
    np.save(f"text_embeddings/text_emb_task{tid}_scale.npy", np.float32(scale))
    
    # Save as HEX for Vivado BRAM initialization
    with open(f"text_embeddings/text_emb_task{tid}_int8.hex", "w") as f:
        for val in emb_int8:
            # Convert python int8 to 2-char hex string
            val_unsigned = int(val) if val >= 0 else (256 + int(val))
            f.write(f"{val_unsigned:02x}\n")
            
    print(f"Task {tid}: max_val={np.max(np.abs(emb)):.4f}, scale={scale:.6f}")

print("Successfully generated 14 INT8 text embeddings.")
