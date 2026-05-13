from ultralytics import YOLO
import torch
import numpy as np
import os
from onnxruntime.quantization import quantize_static, CalibrationDataReader, QuantType, QuantFormat
import cv2
from ultralytics.data.augment import LetterBox

model_path = "../COCO-on-GGNN-vs-FiLM/yolov8n.pt" if os.path.exists("../COCO-on-GGNN-vs-FiLM/yolov8n.pt") else "yolov8n.pt"
model = YOLO(model_path)

print("Exporting YOLOv8n to ONNX (Float32)...")
model.export(format="onnx", imgsz=640, dynamic=False, opset=13)

onnx_model_path = model_path.replace('.pt', '.onnx')
if not os.path.exists(onnx_model_path):
    onnx_model_path = "yolov8n.onnx"

class COCOCalibReader(CalibrationDataReader):
    def __init__(self, img_dir, n=100):
        self.img_dir = img_dir
        self.img_list = [f for f in os.listdir(img_dir) if f.lower().endswith(('.jpg', '.jpeg', '.png'))][:n]
        self.n = len(self.img_list)
        self.idx = 0
        self.letterbox = LetterBox(new_shape=(640, 640), auto=False, stride=32)
        
    def get_next(self):
        if self.idx >= self.n:
            return None
        img_path = os.path.join(self.img_dir, self.img_list[self.idx])
        self.idx += 1
        img0 = cv2.imread(img_path)
        img = self.letterbox(image=img0)
        img = img[..., ::-1].transpose((2, 0, 1))
        img = np.ascontiguousarray(img).astype(np.float32) / 255.0
        img = np.expand_dims(img, axis=0)
        return {"images": img}

print("Quantizing YOLOv8n ONNX model to INT8...")
# Limiting quantization ONLY to Convolution and MatMul layers.
# This protects the highly sensitive DFL head and activation nodes,
# which are usually the cause of dropping accuracy to 0.0.
quantize_static(
    model_input=onnx_model_path,
    model_output="yolov8n_int8.onnx",
    calibration_data_reader=COCOCalibReader(r"D:\RISC_V\RV\data\mscoco\val2014", n=100),
    quant_format=QuantFormat.QDQ,
    weight_type=QuantType.QInt8,
    activation_type=QuantType.QInt8,
    op_types_to_quantize=["Conv", "MatMul", "Gemm"], # ONLY quantize heavy compute nodes
    per_channel=False, 
    reduce_range=True
)

print("Evaluating ORIGINAL (Float32) model accuracy...")
original_model = YOLO(onnx_model_path, task="detect")
original_metrics = original_model.val(data="coco128.yaml", imgsz=640)
print(f"Original Model mAP50-95: {original_metrics.box.map}")

print("Evaluating QUANTIZED (INT8) model accuracy...")
quantized_model = YOLO("yolov8n_int8.onnx", task="detect")
metrics = quantized_model.val(data="coco128.yaml", imgsz=640)
print(f"Quantized Model mAP50-95: {metrics.box.map}")
