# BOJI Q1.0 端侧动作识别模型训练与 Core ML 导出管线

本目录提供 **BOJI Q1.0** 手表端神经网络（基于 ISWC 最佳论文 **TinyHAR** 轻量卷积 + 跨通道自注意力架构）的完整训练与 Core ML 导出脚本。

## 1. 环境准备

建议使用 Mac (Apple Silicon MPS) 或 Linux GPU 机器：

```bash
cd scripts/boji_q1_training
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
```

## 2. 准备数据（开源冷启动 + 真实飞轮闭环）

1. **导出薄肌真实飞轮数据**：登录后台管理面板 `手表识别` 页面，点击右上角「导出训练数据」获取 `boji_q1_flywheel_labeled.jsonl`。
2. **（可选）下载开源健身房 IMU 数据集用于冷启动**：
   - **Microsoft RecoFit**：`https://github.com/microsoft/Exercise-Recognition-from-Wearable-Sensors`（下载 `exercise_data.50.0000_multionly.mat`）
   - **MM-Fit**：`https://github.com/KDMStromback/mm-fit`

## 3. 一键训练并导出 Apple Watch Core ML 模型

先做 15 秒端到端冒烟验证：

```bash
python train_and_export_boji_q1.py --synthetic-smoke --epochs 8 --export-dir ./out
```

正式混合训练：

```bash
python train_and_export_boji_q1.py \
  --dataset-jsonl ./boji_q1_flywheel_labeled.jsonl \
  --recofit-dir ./recofit \
  --epochs 20 --export-dir ./out
```

## 4. 替换 Xcode 端内置模型（零代码改动）

脚本会在 `./out` 目录导出：
- `BojiQ1Segmenter.mlmodel`（单文件 Core ML NeuralNetwork，输入 `imu [1, 6, 100]` Float32 → 输出 `p_active [1, 1]`，内建旋转不变物理通道与 `BatchNorm1d` 归一化，与 `BojiSharedMotion/BojiSetSegmenter.swift` 100% 契约对齐）
- `BojiSenseClassifierQ1.mlmodel`（多类动作族概率头）

直接覆盖工程中的 `BojiClub/BojiQ1Segmenter.mlmodel` 并重新编译即可生效（已同时挂载到 `BojiClub` 与 `BojiClubWatch` Target），无需改一行 Swift 代码。
