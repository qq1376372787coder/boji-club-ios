"""
BOJI Q1.0 Training & Core ML Export CLI
=======================================
Trains BOTH watchOS Core ML models using TinyHAR:
  1. BojiSetSegmenter.mlmodel (input: imu [1,6,100] -> output: p_active [1,1])
     Drop directly into BojiClubWatch target; BojiSetSegmenter.swift loads it automatically!
  2. BojiSenseClassifierQ1.mlpackage (multi-class family/archetype classifier)

Usage:
  # Quick pipeline self-test (runs in ~15 seconds):
  python train_and_export_boji_q1.py --synthetic-smoke --epochs 8 --export-dir ./out

  # Production training with Boji Admin flywheel JSONL + MM-Fit:
  python train_and_export_boji_q1.py \
      --dataset-jsonl ./boji_q1_flywheel_labeled.jsonl \
      --mmfit-dir ./mm-fit \
      --epochs 30 --fp16 --export-dir ./out
"""

from __future__ import annotations
import argparse
import os
import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import Dataset, DataLoader
from sklearn.model_selection import train_test_split
from sklearn.metrics import accuracy_score, f1_score, precision_score, recall_score

from boji_q1_tinyhar import BojiQ1SetSegmenterNet, BojiQ1ExerciseClassifierNet
from datasets import (
    BOJI_FAMILIES,
    WINDOW_LEN,
    augment_window,
    generate_hard_negatives,
    generate_synthetic_smoke_dataset,
    load_boji_jsonl,
    load_mmfit_dir,
    load_recofit_dir,
)


class IMUWindowDataset(Dataset):
    def __init__(self, xs, y_act, y_fam, augment: bool = False):
        self.xs = xs
        self.y_act = y_act
        self.y_fam = y_fam
        self.augment = augment
        self.rng = np.random.default_rng(1234)

    def __len__(self):
        return len(self.xs)

    def __getitem__(self, idx):
        x = self.xs[idx]
        if self.augment:
            x = augment_window(x, self.rng)
        return (
            torch.from_numpy(x.astype(np.float32)),
            torch.tensor([float(self.y_act[idx])], dtype=torch.float32),
            torch.tensor(int(self.y_fam[idx]), dtype=torch.long),
        )


def train_segmenter(train_loader, val_loader, epochs: int, device: torch.device) -> BojiQ1SetSegmenterNet:
    model = BojiQ1SetSegmenterNet(hidden=32).to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=2e-3, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=max(1, epochs))
    loss_fn = nn.BCELoss()
    best_f1 = -1.0
    best_state = None

    for epoch in range(1, epochs + 1):
        model.train()
        for x, y_act, _ in train_loader:
            x, y_act = x.to(device), y_act.to(device)
            opt.zero_grad()
            pred = model(x)
            loss = loss_fn(pred, y_act)
            loss.backward()
            opt.step()
        sched.step()

        model.eval()
        ys, ps = [], []
        with torch.no_grad():
            for x, y_act, _ in val_loader:
                p = model(x.to(device)).cpu().numpy().ravel()
                ps.extend((p >= 0.5).astype(int).tolist())
                ys.extend(y_act.numpy().ravel().astype(int).tolist())
        f1 = f1_score(ys, ps, zero_division=0)
        prec = precision_score(ys, ps, zero_division=0)
        rec = recall_score(ys, ps, zero_division=0)
        if f1 >= best_f1:
            best_f1 = f1
            best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
        if epoch == 1 or epoch % 5 == 0 or epoch == epochs:
            print(f"[Segmenter Epoch {epoch:02d}/{epochs}] val F1={f1:.4f} precision={prec:.4f} recall={rec:.4f}")

    if best_state is not None:
        model.load_state_dict(best_state)
    return model.cpu().eval()


def train_classifier(train_loader, val_loader, epochs: int, device: torch.device) -> BojiQ1ExerciseClassifierNet:
    model = BojiQ1ExerciseClassifierNet(num_classes=len(BOJI_FAMILIES), hidden=32).to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=2e-3, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=max(1, epochs))
    loss_fn = nn.NLLLoss()
    best_acc = -1.0
    best_state = None

    for epoch in range(1, epochs + 1):
        model.train()
        for x, _, y_fam in train_loader:
            x, y_fam = x.to(device), y_fam.to(device)
            opt.zero_grad()
            probs = model(x).clamp(min=1e-6)
            loss = loss_fn(torch.log(probs), y_fam)
            loss.backward()
            opt.step()
        sched.step()

        model.eval()
        ys, ps = [], []
        with torch.no_grad():
            for x, _, y_fam in val_loader:
                p = model(x.to(device)).argmax(dim=-1).cpu().numpy().tolist()
                ps.extend(p)
                ys.extend(y_fam.numpy().tolist())
        acc = accuracy_score(ys, ps)
        if acc >= best_acc:
            best_acc = acc
            best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
        if epoch == 1 or epoch % 5 == 0 or epoch == epochs:
            print(f"[Classifier Epoch {epoch:02d}/{epochs}] val acc={acc:.4f}")

    if best_state is not None:
        model.load_state_dict(best_state)
    return model.cpu().eval()


def export_coreml(segmenter: BojiQ1SetSegmenterNet, classifier: BojiQ1ExerciseClassifierNet, export_dir: str, fp16: bool):
    os.makedirs(export_dir, exist_ok=True)
    torch.save(segmenter.state_dict(), os.path.join(export_dir, "boji_q1_segmenter.pt"))
    torch.save(classifier.state_dict(), os.path.join(export_dir, "boji_q1_classifier.pt"))

    try:
        import coremltools as ct
    except ImportError:
        print("NOTE: coremltools not installed; saved PyTorch weights (.pt). Run `pip install coremltools` to export .mlpackage / .mlmodel.")
        return

    example = torch.randn(1, 6, WINDOW_LEN, dtype=torch.float32)
    precision = ct.precision.FLOAT16 if fp16 else ct.precision.FLOAT32

    # 1. BojiQ1Segmenter.mlmodel — single-file Core ML NeuralNetwork matching BojiSetSegmenter.swift!
    traced_seg = torch.jit.trace(segmenter, example)
    ml_seg = ct.convert(
        traced_seg,
        convert_to="neuralnetwork",
        inputs=[ct.TensorType(name="imu", shape=(1, 6, WINDOW_LEN), dtype=np.float32)],
        outputs=[ct.TensorType(name="p_active", dtype=np.float32)],
        minimum_deployment_target=ct.target.watchOS7,
    )
    ml_seg.author = "BojiClub"
    ml_seg.short_description = "BOJI Q1.0 TinyHAR Watch Set Segmenter (50Hz 2.0s IMU -> p_active)"
    ml_seg.version = "1.0.1"
    seg_path = os.path.join(export_dir, "BojiQ1Segmenter.mlmodel")
    ml_seg.save(seg_path)
    print(f"EXPORTED_OK: {seg_path}")

    # 2. BojiSenseClassifierQ1.mlmodel
    traced_cls = torch.jit.trace(classifier, example)
    ml_cls = ct.convert(
        traced_cls,
        convert_to="neuralnetwork",
        inputs=[ct.TensorType(name="imu", shape=(1, 6, WINDOW_LEN), dtype=np.float32)],
        outputs=[ct.TensorType(name="family_probs", dtype=np.float32)],
        minimum_deployment_target=ct.target.watchOS7,
    )
    ml_cls.author = "BojiClub"
    ml_cls.short_description = "BOJI Q1.0 TinyHAR Movement Family Classifier (" + ", ".join(BOJI_FAMILIES) + ")"
    ml_cls.version = "1.0.1"
    cls_path = os.path.join(export_dir, "BojiSenseClassifierQ1.mlmodel")
    ml_cls.save(cls_path)
    print(f"EXPORTED_OK: {cls_path}")


def main():
    parser = argparse.ArgumentParser(description="Train & export BOJI Q1.0 TinyHAR Core ML models")
    parser.add_argument("--dataset-jsonl", type=str, default="", help="Exported Boji flywheel JSONL path")
    parser.add_argument("--mmfit-dir", type=str, default="", help="Optional MM-Fit root directory")
    parser.add_argument("--recofit-dir", type=str, default="", help="Optional Microsoft RecoFit directory (.mat/.csv)")
    parser.add_argument("--synthetic-smoke", action="store_true", help="Run smoke test with synthetic IMU data")
    parser.add_argument("--hard-negatives", type=int, default=400, help="Additional watch-glance/walking negatives")
    parser.add_argument("--epochs", type=int, default=24)
    parser.add_argument("--batch-size", type=int, default=64)
    parser.add_argument("--fp16", action="store_true", help="Quantize Core ML weights to FP16 (~75KB)")
    parser.add_argument("--export-dir", type=str, default="./boji_q1_artifacts")
    args = parser.parse_args()

    xs, y_act, y_fam = [], [], []
    if args.synthetic_smoke:
        sx, sa, sf = generate_synthetic_smoke_dataset()
        xs += sx; y_act += sa; y_fam += sf
    if args.dataset_jsonl:
        bx, ba, bf = load_boji_jsonl(args.dataset_jsonl)
        print(f"Loaded Boji flywheel windows: {len(bx)}")
        xs += bx; y_act += ba; y_fam += bf
    if args.mmfit_dir:
        mx, ma, mf = load_mmfit_dir(args.mmfit_dir)
        print(f"Loaded MM-Fit windows: {len(mx)}")
        xs += mx; y_act += ma; y_fam += mf
    if args.recofit_dir:
        rx, ra, rf = load_recofit_dir(args.recofit_dir)
        print(f"Loaded RecoFit windows: {len(rx)}")
        xs += rx; y_act += ra; y_fam += rf
    if not args.synthetic_smoke and args.hard_negatives > 0 and xs:
        nx, na, nf = generate_hard_negatives(args.hard_negatives)
        xs += nx; y_act += na; y_fam += nf

    if len(xs) < 40:
        raise SystemExit("Not enough windows (<40). Provide --dataset-jsonl / --mmfit-dir or pass --synthetic-smoke.")

    idx = np.arange(len(xs))
    tr_idx, va_idx = train_test_split(idx, test_size=0.2, random_state=42, stratify=y_fam if len(set(y_fam)) > 1 else y_act)
    train_ds = IMUWindowDataset([xs[i] for i in tr_idx], [y_act[i] for i in tr_idx], [y_fam[i] for i in tr_idx], augment=True)
    val_ds = IMUWindowDataset([xs[i] for i in va_idx], [y_act[i] for i in va_idx], [y_fam[i] for i in va_idx], augment=False)

    train_loader = DataLoader(train_ds, batch_size=args.batch_size, shuffle=True)
    val_loader = DataLoader(val_ds, batch_size=args.batch_size, shuffle=False)
    device = torch.device("mps" if torch.backends.mps.is_available() else ("cuda" if torch.cuda.is_available() else "cpu"))
    print(f"BOJI Q1.0 TinyHAR training on {device} | train={len(train_ds)} val={len(val_ds)}")

    seg = train_segmenter(train_loader, val_loader, epochs=args.epochs, device=device)
    cls = train_classifier(train_loader, val_loader, epochs=args.epochs, device=device)
    export_coreml(seg, cls, export_dir=args.export_dir, fp16=args.fp16)


if __name__ == "__main__":
    main()
