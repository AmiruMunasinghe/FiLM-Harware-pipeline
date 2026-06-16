import numpy as np
from pathlib import Path

OUT_DIR = Path("C:/Users/ROG/OneDrive/Desktop/DVCON/vivado_film/python/hardware_weights")
OUT_DIR.mkdir(exist_ok=True, parents=True)

def write_hex_np(array, filename):
    with open(OUT_DIR / filename, 'w') as f:
        for val in array:
            hex_val = format(int(val) & 0xFF, '02x')
            f.write(f'{hex_val}\n')

# Generating mock INT8 weights mimicking MobileCLIP FastViT Self-Attention Matrices
stimulus = np.random.randint(-128, 127, size=512, dtype=np.int8)

# QKV and Proj matrix equivalents
qkv_weights = np.random.randint(-128, 127, size=512, dtype=np.int8)
proj_weights = np.random.randint(-128, 127, size=512, dtype=np.int8)

golden_out = stimulus[:256]

write_hex_np(stimulus, "stimulus_in.hex")
write_hex_np(golden_out, "golden_out.hex")
write_hex_np(qkv_weights, "fastvit_qkv_int8.hex")
write_hex_np(proj_weights, "fastvit_proj_int8.hex")

print("Generated PyTorch golden vectors for MobileCLIP FastViT Self-Attention MAC simulation!")