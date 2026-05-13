import onnxruntime as ort
import numpy as np

fp32_model = 'yolov8n.onnx'
int8_model = 'yolov8n_int8.onnx'

sess_fp32 = ort.InferenceSession(fp32_model, providers=['CPUExecutionProvider'])
sess_int8 = ort.InferenceSession(int8_model, providers=['CPUExecutionProvider'])

input_name = sess_fp32.get_inputs()[0].name

dummy_input = np.random.randn(*(1, 3, 640, 640)).astype(np.float32)

out_fp32 = sess_fp32.run(None, {input_name: dummy_input})[0]
out_int8 = sess_int8.run(None, {input_name: dummy_input})[0]

f32_flat = out_fp32.flatten()
i8_flat = out_int8.flatten()

sim = np.dot(f32_flat, i8_flat) / (np.linalg.norm(f32_flat) * np.linalg.norm(i8_flat))
print(f"YOLOv8n FP32 vs INT8 Cosine Similarity: {sim:.4f}")
