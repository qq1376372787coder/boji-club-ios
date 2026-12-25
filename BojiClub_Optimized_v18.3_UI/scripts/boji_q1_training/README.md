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

1. **导出薄肌真实飞轮数据**：登录后台管理面板 `BOJI Q1.0 模型` 页面，点击右上角「导出 JSONL 训练集」获取 `boji_q1_flywheel_labeled.jsonl`。
2. **（可选）下载开源健身房 IMU 数据集用于冷启动**：
   - **MM-Fit**：`https://github.com/KDMStromback/mm-fit`（含智能手表与耳机多模态力量数据）
   - **Microsoft RecoFit**：`https://github.com/microsoft/Exercise-Recognition-from-Wearable-Sensors`

## 3. 一键训练并导出 Apple Watch Core ML 模型

先做 15 秒端到端冒烟验证：

```bash
python train_and_export_boji_q1.py --synthetic-smoke --epochs 8 --fp16 --export-dir ./out
```

正式混合训练：

```bash
python train_and_export_boji_q1.py \
  --dataset-jsonl ./boji_q1_flywheel_labeled.jsonl \
  --mmfit-dir ./mm-fit \
  --recofit-dir ./recofit \
  --epochs 30 --fp16 --export-dir ./out
```

## 4. 零代码接入 Xcode Watch 端

脚本会在 `./out` 目录导出：
- `BojiSetSegmenter.mlpackage`（输入 `imu [1, 6, 100]` Float32 → 输出 `p_active [1, 1]`，已内建 `BatchNorm1d` 归一化，与 `BojiSharedMotion/BojiSetSegmenter.swift` 100% 契约对齐）
- `BojiSenseClassifierQ1.mlpackage`（多类动作族概率头）

把 `BojiSetSegmenter.mlpackage` 拖进 Xcode 工程并勾选 `BojiClubWatch` Target，`BojiSetSegmenter.swift` 启动时即自动加载生效，无需改一行 Swift 代码。
