import torch
import torch.nn as nn
from torch.ao.quantization.quantize_fx import prepare_fx, convert_fx
from torch.ao.quantization import get_default_qconfig_mapping
import numpy as np

CLIP_DIM    = 512
FILM_DIM    = 256

class FiLMGenerator(nn.Module):
    def __init__(self, text_dim=CLIP_DIM, film_dim=FILM_DIM, out_dim=CLIP_DIM):
        super().__init__()
        self.gamma_net = nn.Sequential(
            nn.Linear(text_dim, film_dim), nn.ReLU(),
            nn.Linear(film_dim, out_dim),
        )
        self.beta_net = nn.Sequential(
            nn.Linear(text_dim, film_dim), nn.ReLU(),
            nn.Linear(film_dim, out_dim),
        )

    def forward(self, text_feat):
        return self.gamma_net(text_feat), self.beta_net(text_feat)


class FiLMScorer(nn.Module):
    def __init__(self, clip_dim=CLIP_DIM, film_dim=FILM_DIM):
        super().__init__()
        self.film_gen = FiLMGenerator(
            text_dim=clip_dim, film_dim=film_dim, out_dim=clip_dim)
        self.scorer = nn.Sequential(
            nn.Linear(clip_dim, film_dim),   nn.ReLU(),
            nn.Linear(film_dim, film_dim//2), nn.ReLU(),
            nn.Linear(film_dim//2, 1),        nn.Sigmoid(),
        )

    def forward(self, img_feats, text_feat, det_scores):
        N = img_feats.size(0)
        gamma, beta = self.film_gen(text_feat)
        modulated   = gamma.unsqueeze(0) * img_feats + beta.unsqueeze(0)
        modulated   = modulated * det_scores.unsqueeze(1)
        return self.scorer(modulated).squeeze(1)

model_path = r"c:\Users\ROG\OneDrive\Desktop\DVCON\COCO-on-GGNN-vs-FiLM\FiLM\Outputs\film_final.pth"
film = FiLMScorer()
# Ignore shape mismatch for test if need be, but we should load strictly
film.load_state_dict(torch.load(model_path, map_location="cpu"))
film.eval()

# We only quantize the FiLMGenerator and Scorer MLPs using Static Quantization.
# Gamma MLP, Beta MLP, and Scoring MLPs contain standard linear and ReLU layers.
# This makes them perfectly suited for standard QNNPack Static Quantization.

qconfig_mapping = get_default_qconfig_mapping("x86")

# 1. Quantize FiLM Generator (Gamma, Beta)
print("Quantizing FiLM Generator...")
film_gen = film.film_gen
example_text_input = torch.randn(512)

prepared_gen = prepare_fx(film_gen, qconfig_mapping, example_text_input)

# Calibration with dummy text inputs representing normalized text embeddings
with torch.no_grad():
    for _ in range(100):
        dummy_text = torch.randn(512)
        dummy_text = dummy_text / dummy_text.norm(dim=-1, keepdim=True)
        prepared_gen(dummy_text)

quantized_gen = convert_fx(prepared_gen)

# 2. Quantize Scoring MLP (ignoring the manual modulation logic which happens in RTL)
print("Quantizing Scoring MLP...")
scorer_mlp = film.scorer
example_mod_input = torch.randn(1, 512)
prepared_scorer = prepare_fx(scorer_mlp, qconfig_mapping, example_mod_input)

with torch.no_grad():
    for _ in range(100):
        # Dummy modulated input
        dummy_mod = torch.randn(1, 512)
        prepared_scorer(dummy_mod)
        
quantized_scorer = convert_fx(prepared_scorer)

torch.save(quantized_gen.state_dict(), "film_generator_int8.pt")
torch.save(quantized_scorer.state_dict(), "film_scorer_int8.pt")

print("Saved quantized INT8 FiLM components!")
