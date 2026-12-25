#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
新手短片配音 · 交付自检。只用 Python 标准库。

用法：python3 check_film_voice.py 存放13个wav的文件夹
检查：13 个文件是否齐全、格式（WAV / 16bit / 单声道 / ≥22.05kHz）、时长是否超过上限、
      开头结尾静音是否过长、音量是否太小或削波。最后打印一张表，并写出 voice_report.md。
退出码：0 = 全部通过；1 = 有不通过的项。
"""
import math
import os
import struct
import sys
import wave

# (文件名, 文案, 时长上限秒)
LINES = [
    ("BojiFilm_vo01",          "嗨，欢迎来到薄肌。",            2.6),
    ("BojiFilm_vo02",          "今天练什么，已经替你排好了。",    5.0),
    ("BojiFilm_vo03",          "早餐拍一张，剩下的交给我。",      5.0),
    ("BojiFilm_vo04",          "举起……放下。",                 5.0),
    ("BojiFilm_vo05",          "手表帮你数，耳机帮你看。",        4.4),
    ("BojiFilm_vo06",          "今天的你，被认真写下来了。",      5.6),
    ("BojiFilm_vo07",          "每周一，看看自己走了多远。",      4.6),
    ("BojiFilm_vo08_muscle",   "肌肉，一点点长出来。",           5.2),
    ("BojiFilm_vo08_fatloss",  "身体，一天比一天轻。",           5.2),
    ("BojiFilm_vo08_toning",   "线条，一点点出来。",             5.2),
    ("BojiFilm_vo08_strength", "重量，一点点加上去。",           5.2),
    ("BojiFilm_vo08_habit",    "练着练着，就成了习惯。",          5.2),
    ("BojiFilm_vo09",          "从今天的第一组，开始吧。",        3.4),
]


def analyse(path):
    with wave.open(path) as w:
        rate, ch, width, n = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getnframes()
        frames = w.readframes(n)
    info = {"rate": rate, "channels": ch, "bits": width * 8, "seconds": n / rate if rate else 0}
    if width != 2:
        return info
    s = struct.unpack("<%dh" % (len(frames) // 2), frames[: len(frames) // 2 * 2])
    if ch > 1:
        s = s[::ch]
    peak = max((abs(v) for v in s), default=0)
    rms = math.sqrt(sum(v * v for v in s) / len(s)) if s else 0
    loud = [i for i, v in enumerate(s) if abs(v) > 400]
    info.update({
        "peak_db": 20 * math.log10(peak / 32768) if peak else -120,
        "rms_db": 20 * math.log10(rms / 32768) if rms else -120,
        "head": (loud[0] / rate) if loud else 0,
        "tail": ((len(s) - 1 - loud[-1]) / rate) if loud else 0,
    })
    return info


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "."
    rows, failed = [], 0
    for name, text, limit in LINES:
        path = os.path.join(folder, name + ".wav")
        problems = []
        if not os.path.exists(path):
            rows.append((name, "—", limit, "—", "—", "缺文件"))
            failed += 1
            continue
        try:
            a = analyse(path)
        except Exception as e:  # noqa: BLE001
            rows.append((name, "—", limit, "—", "—", f"读不出来：{e}"))
            failed += 1
            continue
        if a["bits"] != 16: problems.append(f"{a['bits']}bit（要 16bit）")
        if a["channels"] != 1: problems.append("不是单声道")
        if a["rate"] < 22050: problems.append(f"采样率 {a['rate']} 太低")
        if a["seconds"] > limit: problems.append(f"超时 {a['seconds'] - limit:.1f}s")
        if a.get("head", 0) > 0.15: problems.append(f"开头静音 {a['head']:.2f}s")
        if a.get("tail", 0) > 0.30: problems.append(f"结尾静音 {a['tail']:.2f}s")
        if a.get("peak_db", 0) > -0.3: problems.append("削波")
        if a.get("rms_db", -120) < -32: problems.append("音量太小")
        if problems: failed += 1
        rows.append((name, f"{a['seconds']:.2f}", limit, f"{a.get('peak_db', 0):.1f}", f"{a.get('rms_db', 0):.1f}",
                     "；".join(problems) or "通过"))
    head = f"{'文件':<24}{'时长s':>7}{'上限s':>7}{'峰值dB':>8}{'RMS dB':>8}  结果"
    print(head); print("-" * len(head))
    for r in rows:
        print(f"{r[0]:<24}{r[1]:>7}{r[2]:>7}{r[3]:>8}{r[4]:>8}  {r[5]}")
    report = os.path.join(folder, "voice_report.md")
    with open(report, "w", encoding="utf-8") as f:
        f.write("| 文件 | 文案 | 时长 s | 上限 s | 峰值 dB | RMS dB | 结果 |\n|---|---|---|---|---|---|---|\n")
        for (name, text, limit), r in zip(LINES, rows):
            f.write(f"| {name} | {text} | {r[1]} | {limit} | {r[3]} | {r[4]} | {r[5]} |\n")
    print(f"\n{'全部通过' if not failed else f'{failed} 个文件不通过'}，报告：{report}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
