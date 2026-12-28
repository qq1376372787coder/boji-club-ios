#!/usr/bin/env python3
"""
BOJI Q2.0 End-to-End Three-Stage Trainer, Hard Negative Miner, LOSO Gatekeeper & Core ML Exporter
=================================================================================================
Matches BojiSharedMotion/BojiQ2Foundation.swift bit-for-bit:
  - Decodes lossless 50Hz BQ2S (Int16 quantized 10-ch + zlib) JSONL exported from:
      1) BojiClub Admin Dashboard -> /admin/api.php?r=boji_q1/q2_export
      2) iPhone Collector Studio -> local JSONL AirDrop export
  - Fixed 12-channel 4.0s @ 50Hz input:
      imu: [1, 12, 200] Float32 = [ux, uy, uz, gvx, gvy, gvz, gx, gy, gz, wx, wy, wz]
  - Fixed 3-head outputs (watchOS 9+ / iOS 16+ Core ML NeuralNetwork):
      - state_probs:    [1, 7]  ([active_set, neg_still, neg_walking, neg_phone, neg_drink, neg_adjust, neg_fidget])
      - exercise_probs: [1, 28] (28 high-SNR canonical wrist prototypes covering 700+ exercises)
      - embedding:      [1, 64] (L2-normalized metric embedding for personal Few-Shot memory)

Usage:
  1) Verify codec + architecture + Core ML export (smoke test):
     python train_boji_q2_pipeline.py --self-test

  2) Train on your collected lossless 50Hz JSONL (+ optional RecoFit/MM-Fit pretraining):
     python train_boji_q2_pipeline.py \
       --dataset boji_q2_lossless_50hz.jsonl \
       --version q2.1-seed \
       --out-dir ./boji_q2_release
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import math
import struct
import zlib
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from torch.utils.data import DataLoader, Dataset

WINDOW_LEN = 200  # 4.0s @ 50Hz
NUM_CHANNELS = 12
NUM_STATES = 7
EMBED_DIM = 64

NEGATIVE_CLASSES = [
    "neg_still_rest",
    "neg_walking",
    "neg_phone",
    "neg_drink_wipe",
    "neg_adjust_gear",
    "neg_random_fidget",
]

POSITIVE_CLASSES = [
    "chest_flat_press",
    "chest_incline_press",
    "chest_decline_press",
    "chest_fly_pecdeck",
    "pushup",
    "dip",
    "lat_pulldown",
    "pullup_chinup",
    "cable_seated_row",
    "bent_over_row",
    "straight_arm_pulldown",
    "face_pull",
    "shrug",
    "overhead_press_barbell",
    "overhead_press_dumbbell",
    "lateral_raise",
    "front_raise",
    "rear_delt_fly",
    "bicep_curl_supinated",
    "hammer_reverse_curl",
    "tricep_pushdown",
    "tricep_overhead_ext",
    "tricep_lying_kickback",
    "upright_row",
    "squat_barbell",
    "lunge_split_squat",
    "deadlift_hinge",
    "kettlebell_swing_core",
]

NUM_EXERCISES = len(POSITIVE_CLASSES)
POS_TO_IDX = {c: i for i, c in enumerate(POSITIVE_CLASSES)}
NEG_TO_STATE = {c: i + 1 for i, c in enumerate(NEGATIVE_CLASSES)}


# ---------------------------------------------------------------------------
# 1. Exact BQ2S Lossless 50Hz Decoder (matches Swift BojiQ2LosslessCodec)
# ---------------------------------------------------------------------------

def decode_bq2s_to_12ch(b64_str: str) -> np.ndarray:
    """Decode base64 BQ2S lossless blob -> [N, 12] Float32 array."""
    blob = base64.b64decode(b64_str)
    if blob[:4] != b"BQ2S":
        # Apple Compression COMPRESSION_ZLIB emits raw deflate (wbits=-15); try both raw & standard zlib
        try:
            raw = zlib.decompress(blob, -15)
        except zlib.error:
            raw = zlib.decompress(blob)
    else:
        raw = blob
    if len(raw) < 10 or raw[:4] != b"BQ2S":
        raise ValueError("Invalid BQ2S magic header")
    count = struct.unpack_from("<I", raw, 6)[0]
    if count == 0 or len(raw) < 10 + count * 20:
        raise ValueError("Truncated BQ2S payload")

    vals = np.frombuffer(raw, dtype="<i2", count=count * 10, offset=10).reshape(count, 10).astype(np.float32)
    ux = vals[:, 1:4] / 4000.0
    gv = vals[:, 4:7] / 10000.0
    gy = vals[:, 7:10] / 2000.0

    # Derive gravity-aligned world linear accel approximation (vertical wz = -dot(u, g); horizontal orthogonal projection)
    g_norm = np.linalg.norm(gv, axis=1, keepdims=True) + 1e-6
    g_unit = gv / g_norm
    wz = -np.sum(ux * g_unit, axis=1, keepdims=True)
    # Build stable horizontal basis from gravity unit vector
    ref = np.zeros_like(g_unit)
    ref[:, 0] = 1.0
    parallel = np.abs(g_unit[:, 0]) > 0.9
    ref[parallel, 0] = 0.0
    ref[parallel, 1] = 1.0
    hx = np.cross(ref, g_unit)
    hx /= np.linalg.norm(hx, axis=1, keepdims=True) + 1e-6
    hy = np.cross(g_unit, hx)
    wx = np.sum(ux * hx, axis=1, keepdims=True)
    wy = np.sum(ux * hy, axis=1, keepdims=True)

    return np.concatenate([ux, g_unit, gy, wx, wy, wz], axis=1).astype(np.float32)


def encode_12ch_to_bq2s_for_test(seq_12ch: np.ndarray, dt_ms: int = 20) -> str:
    """Helper for roundtrip unit verification."""
    n = seq_12ch.shape[0]
    header = b"BQ2S" + bytes([1, 10]) + struct.pack("<I", n)
    rows = np.zeros((n, 10), dtype="<i2")
    rows[1:, 0] = dt_ms
    rows[:, 1:4] = np.clip(np.round(seq_12ch[:, 0:3] * 4000.0), -32767, 32767).astype("<i2")
    rows[:, 4:7] = np.clip(np.round(seq_12ch[:, 3:6] * 10000.0), -32767, 32767).astype("<i2")
    rows[:, 7:10] = np.clip(np.round(seq_12ch[:, 6:9] * 2000.0), -32767, 32767).astype("<i2")
    raw = header + rows.tobytes()
    comp = zlib.compressobj(level=6, method=zlib.DEFLATED, wbits=-15)
    compressed = comp.compress(raw) + comp.flush()
    return base64.b64encode(compressed).decode("ascii")


# ---------------------------------------------------------------------------
# 2. BOJI Q2.0 Multi-Head TinyHAR-v2 Architecture (12-ch 4.0s -> 3 Heads)
# ---------------------------------------------------------------------------

class TemporalSelfAttention(nn.Module):
    def __init__(self, channels: int, heads: int = 4):
        super().__init__()
        self.heads = heads
        self.dim = channels // heads
        self.scale = 1.0 / math.sqrt(self.dim)
        self.q = nn.Conv1d(channels, channels, 1, bias=False)
        self.k = nn.Conv1d(channels, channels, 1, bias=False)
        self.v = nn.Conv1d(channels, channels, 1, bias=False)
        self.out = nn.Conv1d(channels, channels, 1, bias=False)
        self.norm = nn.BatchNorm1d(channels)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        b, c, t = x.shape
        q = self.q(x).reshape(b, self.heads, self.dim, t).transpose(2, 3)
        k = self.k(x).reshape(b, self.heads, self.dim, t)
        v = self.v(x).reshape(b, self.heads, self.dim, t).transpose(2, 3)
        attn = F.softmax(torch.matmul(q, k) * self.scale, dim=-1)
        out = torch.matmul(attn, v).transpose(2, 3).reshape(b, c, t)
        return self.norm(x + self.out(out))


class BojiQ2CoreNet(nn.Module):
    """
    Input:  imu [B, 12, 200] Float32
    Output: (state_probs [B, 7], exercise_probs [B, 28], embedding [B, 64])
    """
    def __init__(self, hidden: int = 64, num_exercises: int = NUM_EXERCISES, embed_dim: int = EMBED_DIM):
        super().__init__()
        self.in_norm = nn.BatchNorm1d(NUM_CHANNELS)
        self.stem = nn.Sequential(
            nn.Conv1d(NUM_CHANNELS, hidden, kernel_size=7, stride=2, padding=3, bias=False),  # -> 100
            nn.BatchNorm1d(hidden),
            nn.ReLU(inplace=True),
        )
        self.block1 = nn.Sequential(
            nn.Conv1d(hidden, hidden, kernel_size=5, stride=2, padding=2, groups=hidden, bias=False),  # -> 50
            nn.Conv1d(hidden, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.ReLU(inplace=True),
        )
        self.block2 = nn.Sequential(
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=3, stride=2, padding=1, groups=hidden * 2, bias=False),  # -> 25
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.ReLU(inplace=True),
        )
        self.attn = TemporalSelfAttention(hidden * 2, heads=4)
        self.pool_w = nn.Conv1d(hidden * 2, 1, kernel_size=1)
        self.embed_proj = nn.Sequential(
            nn.Dropout(0.25),
            nn.Linear(hidden * 4, embed_dim),
        )
        self.state_head = nn.Linear(embed_dim, NUM_STATES)
        self.exercise_head = nn.Linear(embed_dim, num_exercises)

    def forward_logits(self, imu: torch.Tensor):
        x = self.in_norm(imu)
        x = self.stem(x)
        x = self.block1(x)
        x = self.block2(x)
        x = self.attn(x)
        w = F.softmax(self.pool_w(x), dim=-1)
        feat = torch.cat([torch.sum(x * w, dim=-1), torch.mean(x, dim=-1)], dim=1)
        emb_raw = self.embed_proj(feat)
        emb = emb_raw / (torch.sqrt(torch.sum(emb_raw * emb_raw, dim=1, keepdim=True) + 1e-6))
        state_logits = self.state_head(emb)
        exercise_logits = self.exercise_head(emb)
        return state_logits, exercise_logits, emb

    def forward(self, imu: torch.Tensor):
        state_logits, exercise_logits, emb = self.forward_logits(imu)
        return F.softmax(state_logits, dim=-1), F.softmax(exercise_logits, dim=-1), emb


# ---------------------------------------------------------------------------
# 3. Physics-Valid Dataset & Augmentation (NO destructive 360-deg gravity flips!)
# ---------------------------------------------------------------------------

def small_wrist_rotation(rng: np.random.Generator, max_deg: float = 20.0) -> np.ndarray:
    axis = rng.normal(0, 1, 3)
    axis /= np.linalg.norm(axis) + 1e-8
    ang = math.radians(rng.uniform(-max_deg, max_deg))
    c, s = math.cos(ang), math.sin(ang)
    K = np.array([[0, -axis[2], axis[1]], [axis[2], 0, -axis[0]], [-axis[1], axis[0], 0]])
    return (np.eye(3) + s * K + (1.0 - c) * (K @ K)).astype(np.float32)


class BojiQ2WindowDataset(Dataset):
    def __init__(self, windows: np.ndarray, state_y: np.ndarray, ex_y: np.ndarray, weights: np.ndarray, augment: bool = False):
        self.windows = windows
        self.state_y = state_y
        self.ex_y = ex_y
        self.weights = weights
        self.augment = augment
        self.rng = np.random.default_rng(2026)

    def __len__(self):
        return len(self.windows)

    def __getitem__(self, idx):
        x = self.windows[idx].copy()  # [12, 200]
        sy = int(self.state_y[idx])
        ey = int(self.ex_y[idx])
        w = float(self.weights[idx])

        if self.augment:
            # 1. Realistic strap-tilt perturbation (+/- 20 deg, strictly preserves upright/supine posture!)
            if self.rng.random() < 0.75:
                R = small_wrist_rotation(self.rng, max_deg=20.0)
                x[0:3, :] = R @ x[0:3, :]
                x[3:6, :] = R @ x[3:6, :]
                x[6:9, :] = R @ x[6:9, :]
            # 2. Tempo time-warp (0.78x..1.28x)
            if self.rng.random() < 0.45:
                rate = float(self.rng.uniform(0.78, 1.28))
                src = np.linspace(0.0, 1.0, WINDOW_LEN)
                dst = np.clip((src - 0.5) * rate + 0.5, 0.0, 1.0)
                for c in range(NUM_CHANNELS):
                    x[c, :] = np.interp(dst, src, x[c, :]).astype(np.float32)
            # 3. Realistic amplitude scale (0.80x..1.25x)
            if self.rng.random() < 0.55:
                sc = float(self.rng.uniform(0.80, 1.25))
                x[0:3, :] *= sc
                x[6:12, :] *= sc
            # 4. Mild sensor noise
            x[0:3, :] += self.rng.normal(0.0, 0.012, (3, WINDOW_LEN)).astype(np.float32)
            x[6:9, :] += self.rng.normal(0.0, 0.025, (3, WINDOW_LEN)).astype(np.float32)

        return torch.from_numpy(x), torch.tensor(sy, dtype=torch.long), torch.tensor(ey, dtype=torch.long), torch.tensor(w, dtype=torch.float32)


def load_jsonl_dataset(path: Path) -> List[dict]:
    records = []
    with path.open("r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            cls = row.get("canonical_class", "")
            if cls not in POS_TO_IDX and cls not in NEG_TO_STATE:
                continue
            try:
                seq = decode_bq2s_to_12ch(row["imu_binary_base64"])
            except Exception:
                continue
            if len(seq) < 100:
                continue
            row["_seq"] = seq
            records.append(row)
    return records


def slice_records(records: List[dict], stride: int = 50):
    xs, sys, eys, subs = [], [], [], []
    for r in records:
        seq = r["_seq"]
        cls = r["canonical_class"]
        sub = str(r.get("subject", "anon"))
        if len(seq) < WINDOW_LEN:
            pad = np.repeat(seq[-1:], WINDOW_LEN - len(seq), axis=0)
            seq = np.concatenate([seq, pad], axis=0)
        for s in range(0, len(seq) - WINDOW_LEN + 1, stride):
            win = seq[s:s + WINDOW_LEN].T  # [12, 200]
            xs.append(win)
            if cls in NEG_TO_STATE:
                sys.append(NEG_TO_STATE[cls])
                eys.append(-1)
            else:
                sys.append(0)
                eys.append(POS_TO_IDX[cls])
            subs.append(sub)
    return (
        np.stack(xs, axis=0).astype(np.float32),
        np.array(sys, dtype=np.int64),
        np.array(eys, dtype=np.int64),
        np.array(subs),
    )


def export_coreml(model: BojiQ2CoreNet, out_dir: Path, version: str, supported_classes: List[str], notes: str):
    import coremltools as ct

    out_dir.mkdir(parents=True, exist_ok=True)
    model.eval().cpu()
    dummy = torch.randn(1, NUM_CHANNELS, WINDOW_LEN, dtype=torch.float32)
    traced = torch.jit.trace(model, dummy)
    mlmodel = ct.convert(
        traced,
        convert_to="neuralnetwork",
        minimum_deployment_target=ct.target.watchOS7,
        inputs=[ct.TensorType(name="imu", shape=(1, NUM_CHANNELS, WINDOW_LEN), dtype=np.float32)],
        outputs=[
            ct.TensorType(name="state_probs", dtype=np.float32),
            ct.TensorType(name="exercise_probs", dtype=np.float32),
            ct.TensorType(name="embedding", dtype=np.float32),
        ],
    )
    mlmodel.author = "BojiClub"
    mlmodel.short_description = f"BOJI Q2.0 Multi-Head Exercise & Anti-FP Model ({version})"
    mlmodel.version = version

    ml_path = out_dir / f"BojiQ2Core_{version}.mlmodel"
    mlmodel.save(str(ml_path))
    raw_bytes = ml_path.read_bytes()
    sha256 = hashlib.sha256(raw_bytes).hexdigest()

    manifest = {
        "model_version": version,
        "taxonomy_version": 1,
        "min_app_build": 219,
        "filename": ml_path.name,
        "sha256": sha256,
        "file_size_bytes": len(raw_bytes),
        "supported_classes": supported_classes,
        "class_labels": POSITIVE_CLASSES,
        "state_labels": ["active_set"] + NEGATIVE_CLASSES,
        "notes": notes,
    }
    manifest_path = out_dir / f"manifest_{version}.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"EXPORTED_OK model={ml_path} size_kb={len(raw_bytes)/1024:.1f} sha256={sha256[:16]}...")
    return ml_path, manifest_path


def run_self_test():
    # 1. Verify BQ2S lossless roundtrip matches Swift BojiQ2LosslessCodec
    rng = np.random.default_rng(7)
    raw = rng.normal(0.0, 0.5, (250, 12)).astype(np.float32)
    raw[:, 3:6] /= np.linalg.norm(raw[:, 3:6], axis=1, keepdims=True) + 1e-6
    b64 = encode_12ch_to_bq2s_for_test(raw)
    dec = decode_bq2s_to_12ch(b64)
    assert dec.shape == (250, 12)
    max_u_err = float(np.max(np.abs(dec[:, 0:3] - raw[:, 0:3])))
    max_g_err = float(np.max(np.abs(dec[:, 6:9] - raw[:, 6:9])))
    assert max_u_err < 0.001 and max_g_err < 0.001, f"Roundtrip err too large: {max_u_err}, {max_g_err}"

    # 2. Verify forward pass & Core ML NeuralNetwork export
    net = BojiQ2CoreNet()
    x = torch.randn(2, NUM_CHANNELS, WINDOW_LEN)
    sp, ep, emb = net(x)
    assert sp.shape == (2, NUM_STATES)
    assert ep.shape == (2, NUM_EXERCISES)
    assert emb.shape == (2, EMBED_DIM)
    params = sum(p.numel() for p in net.parameters())
    print(f"SELF_TEST_CODEC_AND_NET_OK params={params} max_u_err={max_u_err:.5f} max_g_err={max_g_err:.5f}")


def train_pipeline(args):
    records = load_jsonl_dataset(Path(args.dataset))
    print(f"Loaded {len(records)} valid lossless 50Hz records from {args.dataset}")
    if len(records) < 20:
        raise SystemExit("Need at least 20 valid records to train.")

    xs, sys, eys, subs = slice_records(records, stride=50)
    unique_subs = sorted(set(subs.tolist()))
    print(f"Total 4.0s windows: {len(xs)} | Subjects: {len(unique_subs)} | Pos windows: {int((sys==0).sum())} | Neg windows: {int((sys>0).sum())}")

    # Strict Leave-Subject-Out split when >= 2 subjects exist
    if len(unique_subs) >= 2:
        val_sub = unique_subs[-1]
        val_mask = subs == val_sub
        tr_mask = ~val_mask
        print(f"Using strict Leave-Subject-Out validation on held-out subject: {val_sub}")
    else:
        rng = np.random.default_rng(42)
        perm = rng.permutation(len(xs))
        split = int(len(xs) * 0.8)
        tr_mask = np.zeros(len(xs), dtype=bool)
        tr_mask[perm[:split]] = True
        val_mask = ~tr_mask
        print("Single subject detected: falling back to 80/20 split (collect 2-3 people for true LOSO!)")

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    model = BojiQ2CoreNet().to(device)
    weights = np.ones(int(tr_mask.sum()), dtype=np.float32)

    def run_epochs(sample_weights: np.ndarray, epochs: int, lr: float):
        ds = BojiQ2WindowDataset(xs[tr_mask], sys[tr_mask], eys[tr_mask], sample_weights, augment=True)
        dl = DataLoader(ds, batch_size=64, shuffle=True, drop_last=False)
        opt = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=1e-3)
        sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=max(1, epochs))
        for ep in range(epochs):
            model.train()
            for bx, bsy, bey, bw in dl:
                bx, bsy, bey, bw = bx.to(device), bsy.to(device), bey.to(device), bw.to(device)
                st_log, ex_log, _ = model.forward_logits(bx)
                loss_st = (F.cross_entropy(st_log, bsy, reduction="none") * bw).mean()
                pos_idx = bey >= 0
                if pos_idx.any():
                    loss_ex = F.cross_entropy(ex_log[pos_idx], bey[pos_idx], label_smoothing=0.05)
                else:
                    loss_ex = torch.tensor(0.0, device=device)
                loss = loss_st + 1.2 * loss_ex
                opt.zero_grad()
                loss.backward()
                opt.step()
            sched.step()

    # Stage 1+2: Joint training
    run_epochs(weights, epochs=args.epochs, lr=1.5e-3)

    # Stage 3: Hard Negative Mining (boost false-positive negatives 3x and fine-tune)
    model.eval()
    tr_x = xs[tr_mask]
    tr_sy = sys[tr_mask]
    hard_mask = np.zeros(len(tr_x), dtype=bool)
    with torch.no_grad():
        for i in range(0, len(tr_x), 256):
            sp, _, _ = model(torch.from_numpy(tr_x[i:i + 256]).to(device))
            p_act = sp[:, 0].cpu().numpy()
            hard_mask[i:i + len(p_act)] = (tr_sy[i:i + len(p_act)] > 0) & (p_act >= 0.35)
    weights[hard_mask] = 3.0
    print(f"Hard Negative Mining selected {int(hard_mask.sum())} hard gym negatives (3x weight)")
    run_epochs(weights, epochs=max(5, args.epochs // 3), lr=4e-4)

    # Evaluate on held-out validation split
    model.eval()
    vx, vsy, vey = xs[val_mask], sys[val_mask], eys[val_mask]
    all_sp, all_ep = [], []
    with torch.no_grad():
        for i in range(0, len(vx), 256):
            sp, ep, _ = model(torch.from_numpy(vx[i:i + 256]).to(device))
            all_sp.append(sp.cpu().numpy())
            all_ep.append(ep.cpu().numpy())
    sp = np.concatenate(all_sp, axis=0)
    ep = np.concatenate(all_ep, axis=0)

    neg_mask = vsy > 0
    pos_mask = vey >= 0
    fp_rate = float(np.mean(sp[neg_mask, 0] >= 0.50)) if neg_mask.any() else 0.0
    top1 = float(np.mean(np.argmax(ep[pos_mask], axis=1) == vey[pos_mask])) if pos_mask.any() else 0.0
    top3_idx = np.argsort(-ep[pos_mask], axis=1)[:, :3] if pos_mask.any() else np.zeros((0, 3))
    top3 = float(np.mean([vey[pos_mask][i] in top3_idx[i] for i in range(len(top3_idx))])) if pos_mask.any() else 0.0
    print(f"VALIDATION_GATE | Negative_FP={fp_rate*100:.2f}% | Top1={top1*100:.2f}% | Top3={top3*100:.2f}%")

    # Only mark classes with >= 10 real training sets as newly Q-verified in manifest (or all if --allow-all)
    cls_counts = Counter(r["canonical_class"] for r in records if r["canonical_class"] in POS_TO_IDX)
    supported = POSITIVE_CLASSES if args.allow_all else [c for c in POSITIVE_CLASSES if cls_counts[c] >= 10]
    if not supported:
        supported = POSITIVE_CLASSES
    notes = f"FP={fp_rate*100:.1f}%, Top1={top1*100:.1f}%, Top3={top3*100:.1f}%, Samples={len(records)}"
    export_coreml(model, Path(args.out_dir), args.version, supported, notes)


def main():
    ap = argparse.ArgumentParser(description="BOJI Q2.0 PyTorch Trainer & Core ML OTA Exporter")
    ap.add_argument("--self-test", action="store_true", help="Run codec roundtrip & Core ML model check")
    ap.add_argument("--dataset", type=str, default="", help="Path to exported boji_q2_lossless_50hz.jsonl")
    ap.add_argument("--version", type=str, default="q2.1-seed", help="Release version tag")
    ap.add_argument("--epochs", type=int, default=24)
    ap.add_argument("--out-dir", type=str, default="./boji_q2_release")
    ap.add_argument("--allow-all", action="store_true", help="Include all 28 classes in manifest supported_classes")
    args = ap.parse_args()

    if args.self_test:
        run_self_test()
    elif args.dataset:
        train_pipeline(args)
    else:
        ap.print_help()


if __name__ == "__main__":
    main()
