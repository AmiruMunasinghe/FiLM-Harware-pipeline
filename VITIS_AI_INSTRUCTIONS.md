# compiling YOLO and MobileCLIP for Xilinx DPU on Linux

Since you have a native Linux OS, compiling your PyTorch models with Vitis AI will be significantly smoother. Xilinx officially supports Ubuntu 18.04/20.04/22.04 for the Vitis AI Docker containers.

When you boot into your Linux OS, `git clone` your repository (`https://github.com/AmiruMunasinghe/tc-film-pipeline.git`). Then follow these steps:

## Step 1: Install Docker & Clone Vitis AI
Open a terminal in your Linux environment and run:

```bash
# Clone the Xilinx Vitis AI repository
git clone https://github.com/Xilinx/Vitis-AI.git
cd Vitis-AI

# Pull the Vitis AI PyTorch CPU image
docker pull xilinx/vitis-ai-pytorch-cpu:latest

# Start the docker container (this mounts your current directory into the container)
./docker_run.sh xilinx/vitis-ai-pytorch-cpu:latest
```

## Step 2: Activate the Environment (Inside Docker)
Once the docker container starts, you will see a different command prompt. Activate the PyTorch environment:

```bash
conda activate vitis-ai-pytorch
```

## Step 3: Write the Calibration Script
Vitis AI **requires the original FP32 models** (not the ones you already quantized to `int8`). It uses its own tool (`pytorch_nndct`) to generate the DPU `.xmodel`.

Create a file named `dpu_quantize.py` inside your workspace (which is accessible inside Docker):

```python
import torch
from pytorch_nndct.apis import torch_quantizer

# 1. Load your original FP32 PyTorch Model (Example: MobileCLIP)
# Replace this with how you normally load your FP32 MobileCLIP image encoder
model = torch.load("mobileclip_fp32.pth", map_location=torch.device('cpu'))
model.eval()

# 2. Provide a dummy input tensor matching the exact shape MobileCLIP expects
# Assuming [batch_size=1, channels=3, height=256, width=256]
dummy_input = torch.randn([1, 3, 256, 256])

# 3. Setup Vitis AI Quantizer
quantizer = torch_quantizer('calib', model, dummy_input)
quant_model = quantizer.quant_model

# 4. Calibration Loop
# Xilinx requires 100-1000 real images to calculate the int8 thresholds
print("Starting calibration...")
with torch.no_grad():
    for i in range(100): 
        # Replace this with 100 actual images from your dataset
        real_image_tensor = torch.randn([1, 3, 256, 256]) 
        quant_model(real_image_tensor)

# 5. Export the quantized model for the DPU compiler
print("Exporting model...")
quantizer.export_xmodel(deploy_check=True)
```

Run the script:
```bash
python dpu_quantize.py
```
This will output a folder (usually named `quantize_result/`) containing `.xmodel` and `.prototxt` files.

## Step 4: Compile for the FPGA Architecture target
Now you compile the generated `.xmodel` to get your latency estimations. You need to specify a target architecture. If you target a Kintex/Zynq Ultrascale+ (like the ZCU102 or Kria boards), you use its `arch.json`.

```bash
vai_c_xir -x quantize_result/MobileCLIP_int.xmodel \
          -a /opt/vitis_ai/compiler/arch/DPUCZDX8G/ZCU102/arch.json \
          -n mobileclip_dpu \
          -o dpu_output/
```

## Step 5: Extract the Latency!
The compiler will print out a table at the end of the execution. Look for **Estimated FPS** or **Estimated Latency**.

```text
Target DPU        : DPUCZDX8G
Estimated FPS     : 55.4
Estimated Latency : 18.05 ms   <--- This is the number you need for your DVCon paper!
```

Repeat Steps 3 and 4 for the YOLOv8 backbone. You can then sum up the latency of YOLO (DPU) + MobileCLIP (DPU) + FiLM (Your Custom Verilog) for a complete system latency figure.