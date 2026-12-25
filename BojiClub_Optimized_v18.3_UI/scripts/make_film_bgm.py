#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
新手短片「薄肌的一天」背景音乐 —— 纯代码合成的原创曲（不使用任何采样或第三方素材，版权归你）。

· 120 BPM，A 小调 / C 大调（和 App 里合成的叮、叮咚、收尾和弦同调）
· 小节线落在 1s、3s、5s…：画面换幕（3 / 9 / 15 / 29 / 33 / 45s）都在小节开头
· 结构：0–3 开场氛围 → 3–15 轻律动（拨弦、拍手）→ 15 鼓点进来（健身房）→ 29 收住（冰箱门）
        → 33 夜晚（电钢琴、星星铃声）→ 45 逐渐推高 → 52 重拍收束 + 余音
· 输出：BojiClub/Film/BojiFilm_bgm.m4a（AAC 192k）+ 同名 .wav（备份，不进工程也行）

用法：python3 scripts/make_film_bgm.py   （需要 numpy；转 m4a 需要本机有 ffmpeg，没有就只出 wav）
想改结构 / 音色，改下面的 SCORE 部分即可。
"""
import os
import shutil
import subprocess
import wave

import numpy as np

SR = 44100
DUR = 57.0
N = int(DUR * SR)
RNG = np.random.default_rng(181)
HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "..", "BojiClub", "Film")


# ───────────────────────── 基础工具 ─────────────────────────

def mtof(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def tvec(dur):
    return np.arange(int(dur * SR)) / SR


def fade(x, a=0.002, r=0.01):
    n = x.shape[-1]
    na, nr = max(1, min(n, int(a * SR))), max(1, min(n, int(r * SR)))
    x[..., :na] *= np.linspace(0, 1, na)
    x[..., n - nr:] *= np.linspace(1, 0, nr)
    return x


def fft_filter(x, lo=None, hi=None, order=2):
    n = x.shape[-1]
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    g = np.ones_like(f)
    if hi:
        g = g / np.sqrt(1 + (f / hi) ** (2 * order))
    if lo:
        g = g / np.sqrt(1 + (lo / np.maximum(f, 1e-3)) ** (2 * order))
    return np.fft.irfft(X * g, n)


def stereo(x, pan=0.0):
    a = (pan + 1) * np.pi / 4
    return np.vstack([x * np.cos(a), x * np.sin(a)]) * np.sqrt(2)


class Bus:
    def __init__(self):
        self.x = np.zeros((2, N))

    def add(self, sig, t0, gain=1.0, pan=0.0):
        if sig.ndim == 1:
            sig = stereo(sig, pan)
        i = int(round(t0 * SR))
        s0 = 0
        if i < 0:
            s0, i = -i, 0
        e = min(N, i + sig.shape[1] - s0)
        if e > i:
            self.x[:, i:e] += sig[:, s0:s0 + (e - i)] * gain


# ───────────────────────── 音色 ─────────────────────────

def additive(phase, f_ref, cutoff, kmax=40, square_mix=0.0, slope=2):
    """带限锯齿 / 方波（逐个谐波相加，截止频率可以随时间变化，相当于滤波器扫频）。"""
    cmax = float(np.max(cutoff))
    K = int(max(1, min(kmax, min(15000.0, cmax * 4) // max(f_ref, 1))))
    out = np.zeros_like(phase)
    for k in range(1, K + 1):
        amp = (1 - square_mix) / k + (square_mix / k if k % 2 else 0)
        g = amp / np.sqrt(1 + (k * f_ref / cutoff) ** (2 * slope))
        out += g * np.sin(k * phase + RNG.uniform(0, 2 * np.pi))
    return out


def env_ar(n, attack, release, curve=2.0):
    e = np.ones(n)
    na, nr = min(n, int(attack * SR)), min(n, int(release * SR))
    if na > 0:
        e[:na] = np.linspace(0, 1, na) ** 1.6
    if nr > 0:
        e[n - nr:] *= np.linspace(1, 0, nr) ** curve
    return e


def supersaw(notes, dur, cutoff, voices=3, detune=14.0, attack=0.25, release=0.4, env=None):
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros((2, n))
    for m in notes:
        f = mtof(m)
        for v in range(voices):
            p = 0.0 if voices == 1 else v / (voices - 1) * 2 - 1
            fv = f * 2 ** (p * detune / 1200)
            out += stereo(additive(2 * np.pi * fv * t, fv, cutoff, kmax=36), p * 0.75)
    out /= np.sqrt(voices * len(notes)) * 1.1
    e = env if env is not None else env_ar(n, attack, release)
    return out * e


def pluck(m, dur=0.7, bright=4200.0, decay=0.32):
    f = mtof(m)
    t = tvec(dur)
    c = 350 + bright * np.exp(-t / 0.09)
    x = additive(2 * np.pi * f * t, f, c, kmax=30)
    return fade(x * (1 - np.exp(-t / 0.0015)) * np.exp(-t / decay), 0.0005, 0.02)


def lead(m, dur):
    f = mtof(m)
    t = tvec(dur + 0.14)
    vib = 1 + 0.0045 * np.sin(2 * np.pi * 5.5 * t) * np.clip((t - 0.18) / 0.2, 0, 1)
    ph = 2 * np.pi * np.cumsum(f * vib) / SR
    c = 1300 + 2800 * np.exp(-t / 0.12)
    x = additive(ph, f, c, kmax=26, square_mix=0.35)
    e = (1 - np.exp(-t / 0.006)) * (0.72 + 0.28 * np.exp(-t / 0.18))
    e *= np.clip((dur + 0.12 - t) / 0.12, 0, 1)
    return fade(x * e, 0.001, 0.02)


def bass(m, dur, peak=1400.0, sub=0.35):
    f = mtof(m)
    t = tvec(dur)
    c = 260 + peak * np.exp(-t / 0.09)
    x = additive(2 * np.pi * f * t, f, c, kmax=24) * 0.8 + sub * np.sin(2 * np.pi * f * t)
    return fade(x, 0.003, min(0.03, dur * 0.3))


def ep(notes, dur, gain_top=1.0):
    """电钢琴（FM：调制比 1 + 一点金属击音）。"""
    t = tvec(dur)
    out = np.zeros_like(t)
    for j, m in enumerate(notes):
        f = mtof(m)
        idx = 1.5 * np.exp(-t / 0.45) + 0.25
        car = np.sin(2 * np.pi * f * t + idx * np.sin(2 * np.pi * f * t))
        tine = 0.07 * np.sin(2 * np.pi * 7.0 * f * t) * np.exp(-t / 0.05)
        out += (car + tine) * (gain_top if j == len(notes) - 1 else 1.0)
    out /= np.sqrt(len(notes))
    e = (1 - np.exp(-t / 0.003)) * np.exp(-t / 1.6)
    trem = 0.13 * np.sin(2 * np.pi * 4.4 * t)
    st = np.vstack([out * (1 + trem), out * (1 - trem)]) * e
    return fade(st, 0.001, 0.2)


def bell(m, dur=1.6):
    f = mtof(m)
    t = tvec(dur)
    x = (np.sin(2 * np.pi * f * t)
         + 0.35 * np.sin(2 * np.pi * 2.756 * f * t) * np.exp(-t / 0.25)
         + 0.15 * np.sin(2 * np.pi * 5.404 * f * t) * np.exp(-t / 0.12))
    return fade(x * (1 - np.exp(-t / 0.002)) * np.exp(-t / 0.7), 0.001, 0.05)


def kick(decay=0.32, click=1.0):
    t = tvec(0.5)
    f = 55 + 105 * np.exp(-t / 0.035) + 260 * np.exp(-t / 0.006)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / decay)
    body = np.tanh(2.2 * body) / np.tanh(2.2)
    nz = fft_filter(RNG.standard_normal(len(t)), lo=2000, hi=8000)
    nz /= np.max(np.abs(nz)) + 1e-9
    return fade(body + nz * np.exp(-t / 0.003) * 0.3 * click, 0.0005, 0.03)


def clap(tail=0.13):
    t = tvec(0.45)
    nz = fft_filter(RNG.standard_normal(len(t)), lo=900, hi=3600)
    e = np.zeros(len(t))
    for off in (0.0, 0.011, 0.022):
        tt = t - off
        m = tt >= 0
        e[m] += np.exp(-tt[m] / 0.0055) * 0.8
    tt = t - 0.031
    m = tt >= 0
    e[m] += np.exp(-tt[m] / tail) * 0.75
    x = nz * e
    return fade(x / (np.max(np.abs(x)) + 1e-9), 0.0003, 0.05)


def hat(decay=0.03, lo=7000):
    t = tvec(max(0.12, decay * 6))
    nz = fft_filter(RNG.standard_normal(len(t)), lo=lo, hi=16000)
    x = nz * np.exp(-t / decay) * (1 - np.exp(-t / 0.0008))
    return fade(x / (np.max(np.abs(x)) + 1e-9), 0.0002, 0.02)


def shaker():
    t = tvec(0.12)
    nz = fft_filter(RNG.standard_normal(len(t)), lo=4500, hi=11000)
    x = nz * (1 - np.exp(-t / 0.006)) * np.exp(-t / 0.035)
    return fade(x / (np.max(np.abs(x)) + 1e-9), 0.0005, 0.02)


def snare(tone=190.0, decay=0.11):
    t = tvec(0.35)
    body = (np.sin(2 * np.pi * tone * t) + 0.5 * np.sin(2 * np.pi * tone * 1.75 * t)) * np.exp(-t / 0.05) / 1.5
    nz = fft_filter(RNG.standard_normal(len(t)), lo=1200, hi=9000) * np.exp(-t / decay)
    nz /= np.max(np.abs(nz)) + 1e-9
    return fade(0.55 * body + 0.8 * nz, 0.0003, 0.03)


def crash(dur=3.2, decay=1.1):
    t = tvec(dur)
    chans = []
    for _ in range(2):
        nz = fft_filter(RNG.standard_normal(len(t)), lo=3500, hi=15000)
        nz /= np.std(nz) + 1e-9
        metal = sum(np.sin(2 * np.pi * f * t + RNG.uniform(0, 6.28)) for f in (3120, 4470, 5310, 6890, 8150)) * np.exp(-t / 0.6) * 0.08
        chans.append((nz * 0.25 + metal) * (1 - np.exp(-t / 0.004)) * np.exp(-t / decay))
    return fade(np.vstack(chans), 0.0005, 0.3)


def reverse_crash(dur=1.0):
    c = crash(dur + 0.4, decay=0.7)[:, : int(dur * SR)][:, ::-1].copy()
    t = np.linspace(0, 1, c.shape[1])
    return fade(c * t ** 1.5, 0.01, 0.004)


def sweep_noise(dur, f0, f1, shape, q=1.1):
    """噪声扫频（逐帧带通，中心频率从 f0 走到 f1）。"""
    n = int(dur * SR)
    F, H = 2048, 512
    x = RNG.standard_normal(n + F)
    out = np.zeros(n + F)
    win = np.hanning(F)
    freqs = np.maximum(np.fft.rfftfreq(F, 1 / SR), 1)
    for s in range(0, n, H):
        p = min(1.0, s / n)
        fc = f0 * (f1 / f0) ** p
        g = np.exp(-0.5 * (np.log2(freqs / fc) / q) ** 2)
        out[s:s + F] += np.fft.irfft(np.fft.rfft(x[s:s + F] * win) * g, F) * win
    out = out[:n]
    out /= np.max(np.abs(out)) + 1e-9
    return fade(out * shape(np.arange(n) / n), 0.005, 0.02)


def uplifter(dur, m0, m1):
    t = tvec(dur)
    p = t / dur
    f = mtof(m0) * (mtof(m1) / mtof(m0)) ** (p ** 1.4)
    ph = 2 * np.pi * np.cumsum(f) / SR
    c = 600 + 5000 * p ** 2
    x = additive(ph, mtof(m0), c, kmax=30)
    return fade(x * p ** 2, 0.01, 0.01)


def make_ir(length=2.6, decay=0.62, predelay=0.02, hi=6500):
    n = int(length * SR)
    t = np.arange(n) / SR
    ir = np.zeros((2, n))
    pd = int(predelay * SR)
    for c in range(2):
        nz = fft_filter(RNG.standard_normal(n) * np.exp(-t / decay), lo=200, hi=hi)
        ir[c, pd:] = nz[: n - pd]
    return ir / np.sqrt(np.sum(ir ** 2, axis=1, keepdims=True))


def convolve(x, ir):
    nfft = 1 << int(np.ceil(np.log2(x.shape[1] + ir.shape[1])))
    out = np.zeros_like(x)
    for c in range(2):
        out[c] = np.fft.irfft(np.fft.rfft(x[c], nfft) * np.fft.rfft(ir[c], nfft), nfft)[: x.shape[1]]
    return out


def pingpong(x, delay=0.375, fb=0.38, taps=5, hi=5000):
    d = int(delay * SR)
    mono = (x[0] + x[1]) / 2
    out = np.zeros_like(x)
    for k in range(1, taps + 1):
        sh = d * k
        if sh >= N:
            break
        out[1 if k % 2 else 0, sh:] += mono[: N - sh] * fb ** k
    return np.vstack([fft_filter(out[0], lo=250, hi=hi), fft_filter(out[1], lo=250, hi=hi)])


# ───────────────────────── 谱子 ─────────────────────────

def bar(i):
    """第 i 小节的开头（秒）。120 BPM，一小节 2 秒，第一小节从 1 秒开始。"""
    return 1.0 + 2.0 * i


CH = {
    "Am": [57, 60, 64, 69], "F": [57, 60, 65, 69], "C": [55, 60, 64, 67], "G": [55, 59, 62, 67],
    "Am7": [57, 60, 64, 67], "Fmaj7": [53, 57, 60, 64], "Cmaj7": [55, 59, 60, 64], "G6": [55, 59, 62, 64],
    "Gsus4": [55, 60, 62, 67],
}
ROOT = {"A": 45, "F": 41, "C": 48, "G": 43}
PROG = ["Am", "F", "C", "G", "Am", "F", "G",          # 0–6   开场 / 早上 / 早餐（1–15s）
        "Am", "F", "C", "G", "Am", "F", "G",          # 7–13  健身房（15–29s）
        "F", "G",                                     # 14–15 冰箱门（29–33s）
        "Am7", "Fmaj7", "Cmaj7", "G6", "Am7", "Fmaj7",  # 16–21 夜晚 / 周报（33–45s）
        "Am", "F", "Gsus4"]                           # 22–24 推高（45–51s）


def section(i):
    if i == 0: return "intro"
    if i <= 3: return "morning"
    if i <= 6: return "breakfast"
    if i <= 13: return "drop"
    if i <= 15: return "break"
    if i <= 21: return "night"
    return "build"


def root(ch):
    return ROOT[ch[0]]


# 主旋律（健身房后半段），按和弦写：(第几个八分音符, 音高, 长度/八分音符)
HOOK = {
    "C": [(0, 76, 2), (2, 79, 1), (3, 81, 1), (5, 79, 1), (6, 76, 2)],
    "G": [(0, 74, 2), (2, 79, 1), (3, 83, 1), (5, 81, 1), (6, 79, 2)],
    "Am": [(0, 76, 2), (2, 81, 1), (3, 84, 1), (5, 83, 1), (6, 81, 2)],
    "F": [(0, 77, 2), (2, 81, 1), (3, 84, 1), (5, 86, 1), (6, 84, 2)],
    "G_end": [(0, 79, 3), (3, 83, 1), (4, 86, 4)],
}


def render():
    drums, music, fx, send, dsend = Bus(), Bus(), Bus(), Bus(), Bus()
    kicks = []

    def K(t, g, decay=0.32, side=True):
        drums.add(kick(decay), t, g)
        if side:
            kicks.append(t)

    # ── 开场：0–1 反向气流铺进来，1–3 Am 垫音慢慢打开
    fx.add(sweep_noise(1.0, 1800, 8000, lambda p: p ** 2), 0.0, 0.14)
    fx.add(reverse_crash(1.0), 0.0, 0.18)
    n = int(3.3 * SR)
    c = 350 * (1500 / 350) ** np.clip(np.arange(n) / n, 0, 1)
    pad = supersaw(CH["Am"], 3.3, c, voices=3, attack=1.6, release=0.4)
    music.add(pad, 0.0, 0.55)
    send.add(pad, 0.0, 0.35)
    music.add(bass(33 + 12, 3.0, peak=200, sub=0.9) * env_ar(int(3.0 * SR), 1.5, 0.5), 0.0, 0.22)

    for i, ch in enumerate(PROG):
        st, sec = bar(i), section(i)
        notes, r = CH[ch], root(ch)
        if sec == "intro":
            continue

        # ── 垫音
        if sec == "morning":
            p = supersaw(notes, 2.35, 1100, voices=3, attack=0.25, release=0.35)
            music.add(p, st, 0.30); send.add(p, st, 0.25)
        elif sec == "breakfast":
            if i == 6:
                n = int(2.35 * SR)
                cc = 1300 * (4800 / 1300) ** np.clip(np.arange(n) / int(2.0 * SR), 0, 1)
            else:
                cc = 1300
            p = supersaw(notes, 2.35, cc, voices=3, attack=0.2, release=0.35)
            music.add(p, st, 0.34); send.add(p, st, 0.25)
        elif sec == "drop":
            p = supersaw(notes, 2.3, 6200, voices=5, detune=18, attack=0.02, release=0.3)
            music.add(p, st, 0.42); send.add(p, st, 0.2)
        elif sec == "break":
            p = supersaw(notes, 2.4, 750, voices=3, attack=0.15, release=0.4)
            music.add(p, st, 0.40); send.add(p, st, 0.35)
        elif sec == "night":
            p = supersaw(notes, 2.35, 900, voices=3, attack=0.35, release=0.4)
            music.add(p, st, 0.22); send.add(p, st, 0.3)
        elif sec == "build":
            n = int(2.3 * SR)
            k0 = (i - 22) / 3
            prog = k0 + np.arange(n) / SR / 6.0
            cc = 900 * (6500 / 900) ** np.clip(prog, 0, 1)
            p = supersaw(notes, 2.3, cc, voices=5, detune=16, attack=0.05, release=0.3)
            g = 0.30 + 0.24 * k0
            music.add(p, st, g); send.add(p, st, 0.22)

        # ── 拨弦琶音（早上 / 早餐 / 冰箱门），健身房前两小节用 16 分音符
        pool = [m + 12 for m in notes]
        if sec in ("morning", "breakfast", "break"):
            order = [0, 1, 2, 3, 2, 1, 2, 3]
            for k, idx in enumerate(order):
                x = pluck(pool[idx], 0.7, bright=1600 if sec == "break" else 4200)
                g = 0.26 if sec == "morning" else (0.24 if sec == "breakfast" else 0.22)
                music.add(x, st + k * 0.25, g, pan=(-0.3 if k % 2 else 0.3))
                dsend.add(x, st + k * 0.25, g)
                send.add(x, st + k * 0.25, g * 0.5)
        if sec == "drop" and i in (7, 8):
            for k in range(16):
                x = pluck(pool[[0, 1, 2, 3][k % 4]] + (12 if k % 8 >= 4 else 0), 0.3, bright=3000, decay=0.12)
                music.add(x, st + k * 0.125, 0.13, pan=(-0.4 if k % 2 else 0.4))
                dsend.add(x, st + k * 0.125, 0.1)

        # ── 主旋律（19–29s）
        if sec == "drop" and i >= 9:
            key = "G_end" if i == 13 else ch
            for (k8, m, ln) in HOOK[key]:
                x = lead(m, ln * 0.25 - 0.03)
                music.add(x, st + k8 * 0.25, 0.30)
                dsend.add(x, st + k8 * 0.25, 0.22)
                send.add(x, st + k8 * 0.25, 0.25)

        # ── 电钢琴 + 星星铃声（夜晚）
        if sec == "night":
            x = ep(notes, 2.4)
            music.add(x, st, 0.42); send.add(x, st, 0.35)
            x2 = ep(notes, 1.0)
            music.add(x2, st + 1.25, 0.22); send.add(x2, st + 1.25, 0.25)
            for k in range(8):
                if RNG.random() < 0.24:
                    m = int(RNG.choice([84, 86, 88, 91, 93]))
                    b = bell(m)
                    pan = float(RNG.uniform(-0.6, 0.6))
                    music.add(b, st + k * 0.25, 0.10, pan=pan)
                    dsend.add(b, st + k * 0.25, 0.10)
                    send.add(b, st + k * 0.25, 0.12)

        # ── 贝斯
        if sec == "morning":
            music.add(bass(r, 2.0, peak=180, sub=0.9) * env_ar(int(2.0 * SR), 0.12, 0.2), st, 0.22)
        elif sec == "breakfast":
            if i == 6:
                for k in range(7):          # 最后一拍空出来，给进鼓之前留一口气
                    music.add(bass(r, 0.21, peak=900), st + k * 0.25, 0.42)
            else:
                for k in (1, 3, 5, 7):
                    music.add(bass(r, 0.2, peak=900), st + k * 0.25, 0.46)
        elif sec == "drop":
            pattern = [0, 0, 12, 0, 0, 12, 0, 7]
            for k, d in enumerate(pattern):
                music.add(bass(r + d, 0.22, peak=1500), st + k * 0.25, 0.52)
        elif sec == "break":
            music.add(bass(r, 2.0, peak=260, sub=0.9) * env_ar(int(2.0 * SR), 0.02, 0.4), st, 0.34)
        elif sec == "night":
            music.add(bass(r, 0.9, peak=420, sub=0.9) * env_ar(int(0.9 * SR), 0.01, 0.3), st, 0.36)
            music.add(bass(r + 12, 0.45, peak=420), st + 0.75, 0.24)
            music.add(bass(r, 0.6, peak=420, sub=0.9) * env_ar(int(0.6 * SR), 0.01, 0.3), st + 1.25, 0.26)
        elif sec == "build":
            k0 = (i - 22) / 3
            for k in range(8):
                pk = 600 + 1600 * (k0 + k / 24)
                music.add(bass(r, 0.21, peak=pk), st + k * 0.25, 0.36 + 0.2 * (k0 + k / 24))

        # ── 鼓
        beats = [st + b * 0.5 for b in range(4)]
        if sec == "morning" and i >= 2:
            for b in (1, 3):
                x = fft_filter(clap(0.08), hi=5000)
                drums.add(x, beats[b], 0.16); send.add(x, beats[b], 0.25)
        if sec == "morning":
            for k in range(16):
                drums.add(shaker(), st + k * 0.125, 0.05 + (0.03 if k % 4 == 2 else 0), pan=0.25)
        if sec == "breakfast":
            for b in (0, 2):
                if not (i == 6 and b == 2):
                    K(beats[b], 0.55)
            for b in (1, 3):
                drums.add(clap(), beats[b], 0.30); send.add(clap(), beats[b], 0.3)
            for k in range(8):
                drums.add(hat(0.025), st + k * 0.25, 0.10 if k % 2 else 0.06, pan=0.3)
            for k in range(16):
                drums.add(shaker(), st + k * 0.125, 0.04, pan=-0.25)
        if sec == "drop":
            for b in range(4):
                if not (i == 13 and b == 3):
                    K(beats[b], 0.88)
            for b in (1, 3):
                x = clap()
                drums.add(x, beats[b], 0.42); send.add(x, beats[b], 0.35)
            for b in range(4):
                drums.add(hat(0.16, lo=6000), beats[b] + 0.25, 0.24, pan=0.2)
            for k in range(16):
                drums.add(hat(0.022), st + k * 0.125, 0.11 if k % 2 else 0.07, pan=-0.25)
        if sec == "break":
            if i == 14:
                K(st, 0.6, decay=0.5, side=False)
            for k in range(16):
                drums.add(shaker(), st + k * 0.125, 0.035, pan=0.2)
        if sec == "night":
            for b in (0, 2):
                K(beats[b], 0.42)
            for b in (1, 3):
                x = fft_filter(clap(0.06), hi=4200)
                drums.add(x, beats[b], 0.15); send.add(x, beats[b], 0.3)
            for k in range(8):
                drums.add(hat(0.02), st + k * 0.25, 0.08 if k % 2 else 0.05, pan=0.3)
            for k in range(16):
                drums.add(shaker(), st + k * 0.125, 0.03 + (0.02 if k % 4 == 2 else 0), pan=-0.3)
        if sec == "build":
            k0 = (i - 22) / 3
            if i < 24:
                for b in range(4):
                    K(beats[b], 0.55 + 0.25 * k0)
            else:                        # 最后一小节：底鼓变成八分音符，催一下
                for k in range(8):
                    K(st + k * 0.25, 0.75)
            if i == 22:
                for b in (1, 3):
                    drums.add(clap(), beats[b], 0.3); send.add(clap(), beats[b], 0.3)
            for b in range(4):
                drums.add(hat(0.14, lo=6000), beats[b] + 0.25, 0.10 + 0.06 * k0, pan=0.2)

    # ── 进鼓之前（13–15s）：军鼓滚奏 + 气流上扬 + 反向镲
    for k in range(4):
        drums.add(snare(), 13.0 + k * 0.25, 0.10 + 0.04 * k)
    for k in range(8):
        drums.add(snare(tone=200 + k * 6), 14.0 + k * 0.125, 0.18 + 0.03 * k)
        send.add(snare(), 14.0 + k * 0.125, 0.08)
    fx.add(sweep_noise(2.0, 500, 9000, lambda p: p ** 2), 13.0, 0.30)
    fx.add(reverse_crash(1.0), 14.0, 0.38)

    # ── 健身房：15s 进鼓镲，23s 换句镲
    drums.add(crash(3.2), 15.0, 0.42); send.add(crash(2.0), 15.0, 0.2)
    drums.add(crash(2.4, decay=0.9), 23.0, 0.26)

    # ── 冰箱门（29s）：往下沉的气流
    fx.add(sweep_noise(1.6, 7000, 300, lambda p: (1 - p) ** 1.5), 29.0, 0.26)
    drums.add(crash(2.0, decay=0.8), 29.0, 0.18)
    fx.add(sweep_noise(1.5, 800, 5000, lambda p: p ** 2), 31.5, 0.12)
    fx.add(reverse_crash(1.0), 32.0, 0.20)

    # ── 推高（45–52s）：长气流 + 军鼓越滚越密 + 音高上扬
    def shape_rise(p):
        return p ** 2.2

    fx.add(sweep_noise(6.9, 300, 10000, shape_rise), 45.0, 0.36)
    t = 47.0
    while t < 51.875 - 1e-6:
        if t < 49.0:
            step = 0.25
        elif t < 50.5:
            step = 0.125
        else:
            step = 0.0625
        p = (t - 47.0) / 4.9
        drums.add(snare(tone=190 + 120 * p), t, 0.12 + 0.36 * p)
        send.add(snare(), t, 0.06)
        t += step
    music.add(uplifter(2.9, 48, 72), 49.0, 0.18)
    fx.add(reverse_crash(1.0), 50.9, 0.40)
    # 51–52s 这一拍不能空：G 和弦顶着、底鼓 16 分音符往前推，51.875 才全部停住，留八分之一拍的「吸气」。
    n = int(0.875 * SR)
    g_hold = supersaw(CH["G"] + [74], 0.875, 6500, voices=5, detune=16, env=env_ar(n, 0.01, 0.05))
    music.add(g_hold, 51.0, 0.28); send.add(g_hold, 51.0, 0.18)
    for k in range(7):
        K(51.0 + k * 0.125, 0.30 + 0.04 * k)
    music.add(bass(43, 0.85, peak=1800), 51.0, 0.26)

    # ── 52s 重拍收束：底鼓 + 镲 + C 大调大和弦 + 贝斯 + 电钢琴，然后余音
    K(52.0, 1.0, decay=0.55, side=False)
    drums.add(crash(4.8, decay=1.5), 52.0, 0.62); send.add(crash(3.0), 52.0, 0.3)
    n = int(5.0 * SR)
    tt = np.arange(n) / SR
    hit = supersaw([48, 55, 60, 64, 67, 72, 76], 5.0, 1400 + 3600 * np.exp(-tt / 1.2), voices=5, detune=16,
                   env=(1 - np.exp(-tt / 0.004)) * np.exp(-tt / 2.0))
    music.add(hit, 52.0, 0.85); send.add(hit, 52.0, 0.5)
    music.add(bass(36, 4.5, peak=900, sub=0.8) * np.exp(-tvec(4.5) / 1.6), 52.0, 0.62)
    x = ep([60, 64, 67, 72], 4.5)
    music.add(x, 52.0, 0.32); send.add(x, 52.0, 0.3)
    for k, m in enumerate([84, 88, 91, 96]):
        b = bell(m, 2.5)
        music.add(b, 52.25 + k * 0.125, 0.09, pan=-0.4 + 0.27 * k)
        dsend.add(b, 52.25 + k * 0.125, 0.1)

    # ── 侧链压缩：底鼓一响，垫音和贝斯让一下（健身房最明显）
    t = np.arange(N) / SR
    kt = np.array(sorted(kicks))
    idx = np.searchsorted(kt, t, side="right") - 1
    since = np.where(idx >= 0, t - kt[np.maximum(idx, 0)], 10.0)
    depth = np.zeros(N)
    depth[(t >= 9) & (t < 15)] = 0.25
    depth[(t >= 15) & (t < 29)] = 0.55
    depth[(t >= 33) & (t < 45)] = 0.20
    depth[(t >= 45) & (t < 52)] = 0.45
    duck = 1 - depth * np.exp(-since / 0.13) * (1 - np.exp(-since / 0.004))

    ir = make_ir()
    verb = convolve(send.x, ir)
    echo = pingpong(dsend.x)
    mix = drums.x + music.x * duck + fx.x + 0.55 * verb + 0.6 * echo

    # ── 母带：切掉手机放不出来的超低频（40Hz 以下），6kHz 以上抬一点亮度，再对齐响度、软限幅
    def master_eq(ch):
        X = np.fft.rfft(ch)
        f = np.maximum(np.fft.rfftfreq(len(ch), 1 / SR), 1e-3)
        hp = 1 / np.sqrt(1 + (40 / f) ** 6)
        shelf = 1 + (10 ** (3.5 / 20) - 1) / (1 + (6000 / f) ** 2)
        low_trim = 1 - 0.3 / (1 + (f / 70) ** 4)      # 70Hz 以下再收 3dB，给贝斯的泛音让位
        return np.fft.irfft(X * hp * shelf * low_trim, len(ch))
    mix = np.vstack([master_eq(mix[0]), master_eq(mix[1])])
    body = mix[:, int(1 * SR): int(52 * SR)]
    rms = np.sqrt(np.mean(body ** 2))
    target = 10 ** (-16.5 / 20)
    mix *= target / (rms + 1e-12)
    ceiling = 10 ** (-1.0 / 20)
    mix = np.tanh(mix / ceiling) * ceiling
    mix = fade(mix, 0.01, 1.2)
    return mix


def write_wav(path, x):
    pcm = (np.clip(x, -1, 1).T * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    mix = render()
    wav = os.path.join(OUT_DIR, "BojiFilm_bgm.wav")
    write_wav(wav, mix)
    print("wav:", os.path.abspath(wav))
    ff = shutil.which("ffmpeg")
    if ff:
        m4a = os.path.join(OUT_DIR, "BojiFilm_bgm.m4a")
        subprocess.run([ff, "-y", "-loglevel", "error", "-i", wav, "-c:a", "aac", "-b:a", "192k", "-f", "mp4", m4a], check=True)
        os.remove(wav)
        print("m4a:", os.path.abspath(m4a))
    else:
        print("没找到 ffmpeg：先用 wav（App 也能直接播放），需要压缩时再转 m4a。")


if __name__ == "__main__":
    main()
