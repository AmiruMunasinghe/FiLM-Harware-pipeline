import numpy as np
from pathlib import Path

OUT_DIR = Path("C:/Users/ROG/OneDrive/Desktop/DVCON/vivado_film/python/hardware_weights")
OUT_DIR.mkdir(exist_ok=True, parents=True)

def write_hex_np(array, filename):
    with open(OUT_DIR / filename, 'w') as f:
        for val in array:
            hex_val = format(int(val) & 0xFF, '02x')
            f.write(f'{hex_val}\n')

# 1. Generate 512 integers for dummy input
stimulus = np.random.randint(-128, 127, size=512, dtype=np.int8)

# 2. Golden Output matching our current film_mlp.v logic wrapper
# Our mocked film_mlp.v does: data_out <= data_in[OUT_DIM*8-1:0];
# which echoes the exact first 256 packed vectors.
golden_out = stimulus[:256]

write_hex_np(stimulus, "stimulus_in.hex")
write_hex_np(golden_out, "golden_out.hex")

print("Generated stimulus_in.hex and golden_out.hex for RTL validation!")
