import torch
import numpy as np
import os
from pathlib import Path

OUT_DIR = Path("hardware_weights")
OUT_DIR.mkdir(exist_ok=True)

def write_hex(tensor, filename):
    tensor_np = tensor.detach().numpy().flatten()
    with open(OUT_DIR / filename, 'w') as f:
        for val in tensor_np:
            hex_val = format(int(val) & 0xFF, '02x')
            f.write(f'{hex_val}\n')

def extract_and_save(state_dict, prefix=""):
    for key, value in state_dict.items():
        if '_packed_params._packed_params' in key:
            try:
                # The tuple is (weight, bias)
                weight, bias = value
                int_weight = weight.int_repr()
                safe_key = key.replace("._packed_params._packed_params", "").replace(".", "_")
                filename = f"{prefix}_{safe_key}_weight_int8.hex"
                write_hex(int_weight, filename)
                print(f"Exported {filename} with shape {weight.shape}")
                
                if bias is not None:
                    # bias might be fp32 or qint32 depending on quantization scheme
                    # For hardware, we usually need it too, but let's just log it
                    print(f"  Note: Bias found for {safe_key}")
            except Exception as e:
                print(f"Failed on {key}: {e}")

print("Loading quantized FiLM generator weights...")
gen_state = torch.load("film_generator_int8.pt")
extract_and_save(gen_state, "gen")

print("Loading quantized FiLM scorer weights...")
scorer_state = torch.load("film_scorer_int8.pt")
extract_and_save(scorer_state, "scorer")
print("Done!")
