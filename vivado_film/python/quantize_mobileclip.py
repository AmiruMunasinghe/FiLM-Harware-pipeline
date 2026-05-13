import open_clip
import torch
import numpy as np
import os
from PIL import Image

print("Loading MobileCLIP-S1...")
model, _, preprocess = open_clip.create_model_and_transforms("MobileCLIP-S1", pretrained="datacompdr")
image_encoder = model.visual.eval()

print("Applying Dynamic Quantization to Linear layers...")
# For Vision Transformers and CLIP models, Static FX Quantization aggressively destroys 
# LayerNorms, GeLUs, and attention weights. The standard community approach for CLIP 
# models in PyTorch is converting them using Dynamic Weight Quantization.
model_int8 = torch.ao.quantization.quantize_dynamic(
    image_encoder, 
    {torch.nn.Linear}, 
    dtype=torch.qint8
)

img_dir = r"D:\RISC_V\RV\data\mscoco\val2014"
img_list = [f for f in os.listdir(img_dir) if f.lower().endswith(('.jpg', '.jpeg', '.png'))][:100]

print("Evaluating similarity on real image...")
with torch.no_grad():
    test_img = Image.open(os.path.join(img_dir, img_list[0])).convert('RGB')
    test_input = preprocess(test_img).unsqueeze(0)
    
    fp32_feat = image_encoder(test_input)
    # L2 Normalize feature before computing Cosine Similarity
    fp32_feat = torch.nn.functional.normalize(fp32_feat, dim=-1)
    
    int8_feat = model_int8(test_input)
    int8_feat = torch.nn.functional.normalize(int8_feat, dim=-1)
    
    cos_sim = torch.sum(fp32_feat * int8_feat, dim=-1).mean()
    print(f"Cosine similarity FP32 vs INT8: {cos_sim:.4f}")

print("Saving INT8 state dict...")
torch.save(model_int8.state_dict(), "mobileclip_image_int8.pt")
print("Finished MobileCLIP quantization!")
