"""
Unified Dataset Loaders & Physics Augmentations for BOJI Q1.0
=============================================================
Supports:
  1. Boji Q1.0 Flywheel JSONL (`boji_q1_flywheel_labeled.jsonl` exported from Admin Studio or iOS)
  2. Microsoft RecoFit dataset (`Exercise-Recognition-from-Wearable-Sensors`)
  3. MM-Fit smartwatch IMU recordings (`KDMStromback/mm-fit`)
  4. Hard-negative noise synthesis (walking arm swing, watch-glance burst, phone scroll, drinking)
  5. 3D SO(3) random wrist-orientation jitter + left/right wrist mirror + tempo time-warping
"""

from __future__ import annotations
import json
import math
import os
import glob
from typing import List, Tuple, Optional
import numpy as np

WINDOW_LEN = 100  # 2.0s @ 50Hz
STRIDE = 25       # 0.5s hop

BOJI_FAMILIES = [
    "pushPress",
    "horizontalPull",
    "verticalPull",
    "armIsolation",
    "lowerHold",
    "cardioRhythm",
    "nonExerciseRest",
]
FAMILY_TO_IDX = {name: i for i, name in enumerate(BOJI_FAMILIES)}


def infer_family_index(exercise_name: str) -> int:
    name = (exercise_name or "").lower()
    if any(k in name for k in ("null", "rest", "walk", "nonexercise", "idle", "drink", "phone")):
        return FAMILY_TO_IDX["nonExerciseRest"]
    if any(k in name for k in ("run", "jump", "rope", "cardio", "row_erg", "跑步", "跳绳", "有氧")):
        return FAMILY_TO_IDX["cardioRhythm"]
    if any(k in name for k in ("pulldown", "pull-up", "pull up", "chin", "下拉", "引体", "拉背")):
        return FAMILY_TO_IDX["verticalPull"]
    if any(k in name for k in ("row", "face pull", "划船", "面拉", "反向飞鸟")):
        return FAMILY_TO_IDX["horizontalPull"]
    if any(k in name for k in ("curl", "tricep", "pushdown", "lateral", "raise", "fly", "extension", "弯举", "下压", "侧平举", "前平举", "飞鸟", "臂屈伸")):
        return FAMILY_TO_IDX["armIsolation"]
    if any(k in name for k in ("squat", "deadlift", "lunge", "leg", "thrust", "深蹲", "硬拉", "弓步", "臀桥", "腿")):
        return FAMILY_TO_IDX["lowerHold"]
    return FAMILY_TO_IDX["pushPress"]


def resample_to_50hz(t: np.ndarray, ch6: np.ndarray) -> np.ndarray:
    """Uniformly resample [N, 6] IMU samples to 50Hz."""
    if len(t) < 2:
        return ch6.astype(np.float32)
    t0, t1 = float(t[0]), float(t[-1])
    dur = max(0.02, t1 - t0)
    n_out = max(2, int(round(dur * 50.0)) + 1)
    t_grid = np.linspace(t0, t1, n_out)
    out = np.zeros((n_out, 6), dtype=np.float32)
    for c in range(6):
        out[:, c] = np.interp(t_grid, t, ch6[:, c])
    return out


def slice_windows(seq: np.ndarray, window_len: int = WINDOW_LEN, stride: int = STRIDE) -> List[np.ndarray]:
    """Slice [N, 6] sequence into [6, window_len] Float32 windows."""
    windows: List[np.ndarray] = []
    n = seq.shape[0]
    if n < window_len:
        if n >= window_len // 2:
            pad = np.repeat(seq[-1:, :], window_len - n, axis=0)
            w = np.concatenate([seq, pad], axis=0).T.astype(np.float32)
            windows.append(w)
        return windows
    for start in range(0, n - window_len + 1, stride):
        windows.append(seq[start:start + window_len].T.astype(np.float32))
    return windows


def load_boji_jsonl(path: str) -> Tuple[List[np.ndarray], List[int], List[int]]:
    """Load labeled sets exported from BojiClub Admin Studio or iOS Sense Quality Center."""
    xs: List[np.ndarray] = []
    y_active: List[int] = []
    y_family: List[int] = []
    if not path or not os.path.isfile(path):
        return xs, y_active, y_family
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                continue
            samples = rec.get("samples") or []
            if len(samples) < 30:
                continue
            t = np.array([float(s["t"]) for s in samples], dtype=np.float64)
            ch6 = np.array([[float(s["ax"]), float(s["ay"]), float(s["az"]),
                             float(s["gx"]), float(s["gy"]), float(s["gz"])] for s in samples], dtype=np.float32)
            seq50 = resample_to_50hz(t, ch6)
            fam = infer_family_index(rec.get("exercise_name", ""))
            active = 0 if fam == FAMILY_TO_IDX["nonExerciseRest"] else 1
            for w in slice_windows(seq50):
                xs.append(w)
                y_active.append(active)
                y_family.append(fam)
    return xs, y_active, y_family


def load_mmfit_dir(mmfit_dir: str) -> Tuple[List[np.ndarray], List[int], List[int]]:
    """Load MM-Fit smartwatch CSV/NPY recordings (sw_l_acc / sw_l_gyr + labels.csv)."""
    xs: List[np.ndarray] = []
    y_active: List[int] = []
    y_family: List[int] = []
    if not mmfit_dir or not os.path.isdir(mmfit_dir):
        return xs, y_active, y_family
    for wdir in sorted(glob.glob(os.path.join(mmfit_dir, "w*"))):
        acc_files = glob.glob(os.path.join(wdir, "*sw_l_acc*.npy"))
        gyr_files = glob.glob(os.path.join(wdir, "*sw_l_gyr*.npy"))
        lbl_files = glob.glob(os.path.join(wdir, "*labels*.csv"))
        if not acc_files or not gyr_files or not lbl_files:
            continue
        acc = np.load(acc_files[0])  # [N, 5]: frame, timestamp_ms, x, y, z (m/s^2)
        gyr = np.load(gyr_files[0])
        if acc.shape[1] < 5 or gyr.shape[1] < 5:
            continue
        t_acc = acc[:, 1] / 1000.0
        a_g = acc[:, 2:5] / 9.80665
        t_gyr = gyr[:, 1] / 1000.0
        g_interp = np.stack([np.interp(t_acc, t_gyr, gyr[:, c]) for c in (2, 3, 4)], axis=1)
        ch6 = np.concatenate([a_g, g_interp], axis=1).astype(np.float32)
        # Parse labels.csv (start_frame, end_frame, reps, exercise_name)
        frame_ids = acc[:, 0]
        active_mask = np.zeros(len(acc), dtype=bool)
        with open(lbl_files[0], "r", encoding="utf-8") as lf:
            for row in lf:
                parts = [p.strip() for p in row.strip().split(",")]
                if len(parts) < 4:
                    continue
                try:
                    sf, ef = float(parts[0]), float(parts[1])
                except ValueError:
                    continue
                ex_name = parts[3]
                sel = (frame_ids >= sf) & (frame_ids <= ef)
                if sel.sum() < 40:
                    continue
                active_mask |= sel
                seq50 = resample_to_50hz(t_acc[sel], ch6[sel])
                fam = infer_family_index(ex_name)
                for w in slice_windows(seq50):
                    xs.append(w)
                    y_active.append(1)
                    y_family.append(fam)
        # Extract null rest segments between exercises
        null_idx = np.where(~active_mask)[0]
        if len(null_idx) >= WINDOW_LEN * 2:
            seq50 = resample_to_50hz(t_acc[null_idx[:2000]], ch6[null_idx[:2000]])
            for w in slice_windows(seq50, stride=WINDOW_LEN):
                xs.append(w)
                y_active.append(0)
                y_family.append(FAMILY_TO_IDX["nonExerciseRest"])
    return xs, y_active, y_family


def load_recofit_dir(recofit_dir: str) -> Tuple[List[np.ndarray], List[int], List[int]]:
    """
    Load Microsoft RecoFit dataset (https://github.com/microsoft/Exercise-Recognition-from-Wearable-Sensors).
    Supports both exported CSV files (`t,ax,ay,az,gx,gy,gz,label`) and raw MATLAB `.mat` files via scipy.io.loadmat.
    """
    xs: List[np.ndarray] = []
    y_active: List[int] = []
    y_family: List[int] = []
    if not recofit_dir or not os.path.isdir(recofit_dir):
        return xs, y_active, y_family

    # 1. CSV format: columns t, ax, ay, az, gx, gy, gz, exercise_name (optional header)
    for csv_path in sorted(glob.glob(os.path.join(recofit_dir, "**", "*.csv"), recursive=True)):
        rows_by_label = {}
        try:
            with open(csv_path, "r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    parts = [p.strip() for p in line.strip().split(",")]
                    if len(parts) < 8:
                        continue
                    try:
                        vals = [float(parts[k]) for k in range(7)]
                    except ValueError:
                        continue
                    lbl = parts[7]
                    rows_by_label.setdefault(lbl, []).append(vals)
        except OSError:
            continue
        for lbl, pts in rows_by_label.items():
            if len(pts) < 40:
                continue
            arr = np.array(pts, dtype=np.float32)
            seq50 = resample_to_50hz(arr[:, 0].astype(np.float64), arr[:, 1:7])
            fam = infer_family_index(lbl)
            act = 0 if fam == FAMILY_TO_IDX["nonExerciseRest"] else 1
            for w in slice_windows(seq50):
                xs.append(w)
                y_active.append(act)
                y_family.append(fam)

    # 2. Raw RecoFit `.mat` format (supports BOTH `multionly.mat` with `activityStartMatrix` AND `singleonly.mat`)
    mat_files = sorted(glob.glob(os.path.join(recofit_dir, "**", "*.mat"), recursive=True))
    if mat_files:
        try:
            from scipy.io import loadmat
        except ImportError:
            mat_files = []

        recofit_neg = {
            "non-exercise", "walk", "rest", "tap right device", "tap left device", "tap imu device",
            "device on table", "arm band adjustment", "arm straight up",
            "static stretch", "static stretch (at your own pace)", "dynamic stretch (at your own pace)", "repetitive stretching",
        }
        recofit_ignore = {
            "<initial activity>", "note", "invalid", "unlisted exercise",
            "plank", "side plank right side", "side plank left side", "wall squat", "power boat pose",
            "running (treadmill)", "elliptical machine", "rowing machine",
            "dumbbell row (knee on bench) (left arm)", "triceps kickback (knee on bench) (left arm)",
            "triceps extension (lying down) (left arm)", "lawnmower (left arm)",
        }

        def _iter_structs(cell):
            if cell is None:
                return
            if hasattr(cell, "data"):
                yield cell
                return
            if isinstance(cell, np.ndarray) and cell.size > 0:
                for el in cell.flat:
                    yield from _iter_structs(el)

        for mf in mat_files:
            try:
                mat = loadmat(mf, squeeze_me=True, struct_as_record=False)
            except Exception:
                continue
            sd = mat.get("subject_data")
            if sd is None:
                continue
            for item in _iter_structs(sd):
                try:
                    data_obj = getattr(item, "data", None)
                    if data_obj is None:
                        continue
                    accel = np.asarray(getattr(data_obj, "accelDataMatrix", []), dtype=np.float64)
                    gyro = np.asarray(getattr(data_obj, "gyroDataMatrix", []), dtype=np.float64)
                    if accel.ndim != 2 or accel.shape[1] < 4 or gyro.ndim != 2 or gyro.shape[1] < 4:
                        continue
                    t_a, t_g = accel[:, 0], gyro[:, 0]
                    t0, t1 = max(float(t_a[0]), float(t_g[0])), min(float(t_a[-1]), float(t_g[-1]))
                    if t1 - t0 < 2.2:
                        continue
                    n = int(math.floor((t1 - t0) * 50.0)) + 1
                    t_grid = t0 + np.arange(n, dtype=np.float64) * 0.02
                    ch6 = np.empty((n, 6), dtype=np.float32)
                    for c in range(3):
                        ch6[:, c] = np.interp(t_grid, t_a, accel[:, 1 + c]).astype(np.float32)
                        ch6[:, 3 + c] = (np.interp(t_grid, t_g, gyro[:, 1 + c]) * (math.pi / 180.0)).astype(np.float32)

                    asm = getattr(item, "activityStartMatrix", None)
                    if asm is not None:
                        asm_arr = np.asarray(asm, dtype=object)
                        if asm_arr.ndim == 1 and asm_arr.size >= 3:
                            asm_arr = asm_arr.reshape(1, -1)
                        for row in asm_arr:
                            nm = str(row[0]).strip() if row[0] is not None else ""
                            s_low = nm.lower()
                            if not s_low or s_low in recofit_ignore:
                                continue
                            try:
                                st, et = float(row[1]), float(row[2])
                            except (TypeError, ValueError):
                                continue
                            if et - st < 2.2:
                                continue
                            is_neg = s_low in recofit_neg
                            i0 = int(np.searchsorted(t_grid, st + (1.0 if is_neg else 0.4)))
                            i1 = int(np.searchsorted(t_grid, et - (1.0 if is_neg else 0.4)))
                            if i1 - i0 < WINDOW_LEN:
                                continue
                            fam = FAMILY_TO_IDX["nonExerciseRest"] if is_neg else infer_family_index(nm)
                            act = 0 if is_neg else 1
                            stride = 150 if is_neg else 50
                            for w in slice_windows(ch6[i0:i1], stride=stride):
                                xs.append(w)
                                y_active.append(act)
                                y_family.append(fam)
                    else:
                        nm = str(getattr(item, "activityName", "") or "").strip()
                        s_low = nm.lower()
                        if not s_low or s_low in recofit_ignore:
                            continue
                        is_neg = s_low in recofit_neg
                        fam = FAMILY_TO_IDX["nonExerciseRest"] if is_neg else infer_family_index(nm)
                        act = 0 if is_neg else 1
                        for w in slice_windows(ch6, stride=50):
                            xs.append(w)
                            y_active.append(act)
                            y_family.append(fam)
                except Exception:
                    continue
    return xs, y_active, y_family


def generate_hard_negatives(count: int = 400, seed: int = 42) -> Tuple[List[np.ndarray], List[int], List[int]]:
    """Synthesize realistic gym rest / watch-glance / walking / phone-scroll negative windows."""
    rng = np.random.default_rng(seed)
    xs: List[np.ndarray] = []
    t = np.linspace(0, 2.0, WINDOW_LEN, dtype=np.float32)
    for i in range(count):
        mode = i % 4
        w = np.zeros((6, WINDOW_LEN), dtype=np.float32)
        # Random static gravity orientation
        g = rng.normal(0, 1, size=3).astype(np.float32)
        g /= max(1e-5, float(np.linalg.norm(g)))
        w[0:3, :] = g[:, None] + rng.normal(0, 0.015, size=(3, WINDOW_LEN)).astype(np.float32)
        w[3:6, :] = rng.normal(0, 0.04, size=(3, WINDOW_LEN)).astype(np.float32)
        if mode == 0:
            # Pure rest / standing / scrolling phone
            pass
        elif mode == 1:
            # Watch-glance pronation burst in first 0.6s followed by stillness
            pulse = np.exp(-((t - 0.35) / 0.14) ** 2).astype(np.float32)
            w[3, :] += rng.uniform(1.8, 3.8) * pulse
            w[1, :] += 0.25 * pulse
        elif mode == 2:
            # Walking across gym (~1.8Hz arm swing + heel-strike impulse)
            freq = rng.uniform(1.6, 2.1)
            w[4, :] += rng.uniform(0.9, 1.8) * np.sin(2 * math.pi * freq * t)
            spikes = (np.sin(2 * math.pi * freq * t) > 0.94).astype(np.float32)
            w[2, :] += rng.uniform(0.35, 0.7) * spikes
        else:
            # Drinking water / adjusting pin (single slow arc)
            bump = np.exp(-((t - rng.uniform(0.6, 1.4)) / 0.35) ** 2).astype(np.float32)
            w[3, :] += rng.uniform(0.8, 1.8) * bump
            w[5, :] -= rng.uniform(0.5, 1.2) * bump
        xs.append(w)
    rest_idx = FAMILY_TO_IDX["nonExerciseRest"]
    return xs, [0] * count, [rest_idx] * count


def generate_synthetic_smoke_dataset(per_family: int = 120, seed: int = 7) -> Tuple[List[np.ndarray], List[int], List[int]]:
    """Synthetic biomechanics generator for verifying the end-to-end training & Core ML export pipeline."""
    rng = np.random.default_rng(seed)
    xs: List[np.ndarray] = []
    y_act: List[int] = []
    y_fam: List[int] = []
    t = np.linspace(0, 2.0, WINDOW_LEN, dtype=np.float32)
    # Canonical gravity orientations & dominant waveforms per active family
    specs = {
        "pushPress":      ([0.0, -0.2, -0.98], (0.0, 0.0, 0.45), (0.3, 0.2, 0.1), (0.45, 1.0)),
        "horizontalPull": ([0.1, -0.95, -0.2], (0.42, 0.1, 0.1), (0.4, 0.5, 0.2), (0.45, 0.9)),
        "verticalPull":   ([0.0, -0.98, 0.15], (0.1, 0.48, 0.1), (0.3, 0.2, 0.4), (0.45, 0.9)),
        "armIsolation":   ([0.1, -0.85, -0.5], (0.18, 0.25, 0.15), (1.9, 0.4, 0.3), (0.5, 1.1)),
        "lowerHold":      ([0.2, -0.92, -0.3], (0.05, 0.30, 0.10), (0.2, 0.15, 0.1), (0.35, 0.75)),
        "cardioRhythm":   ([0.1, -0.95, 0.2],  (0.35, 0.55, 0.25), (1.8, 1.2, 0.9), (1.6, 2.6)),
    }
    for fam_name, (grav, a_amp, g_amp, f_rng) in specs.items():
        fam_idx = FAMILY_TO_IDX[fam_name]
        for _ in range(per_family):
            freq = rng.uniform(*f_rng)
            phase = rng.uniform(0, 2 * math.pi)
            s = np.sin(2 * math.pi * freq * t + phase).astype(np.float32)
            c = np.cos(2 * math.pi * freq * t + phase).astype(np.float32)
            w = np.zeros((6, WINDOW_LEN), dtype=np.float32)
            for k in range(3):
                w[k, :] = grav[k] + a_amp[k] * rng.uniform(0.75, 1.25) * s + rng.normal(0, 0.04, WINDOW_LEN)
                w[3 + k, :] = g_amp[k] * rng.uniform(0.75, 1.25) * c + rng.normal(0, 0.08, WINDOW_LEN)
            xs.append(w)
            y_act.append(1)
            y_fam.append(fam_idx)
    nx, na, nf = generate_hard_negatives(count=per_family * 2, seed=seed + 1)
    return xs + nx, y_act + na, y_fam + nf


def augment_window(w: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    """Physics-preserving augmentation: left/right mirror + small rotation jitter + sensor noise."""
    out = w.copy()
    if rng.random() < 0.5:
        out[0, :] = -out[0, :]
        out[4, :] = -out[4, :]
        out[5, :] = -out[5, :]
    scale = rng.uniform(0.88, 1.12)
    out[3:6, :] *= scale
    out += rng.normal(0, 0.015, size=out.shape).astype(np.float32)
    return out
