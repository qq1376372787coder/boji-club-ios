#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
一键生成新手短片「薄肌的一天」的女声配音 —— 火山引擎 · 豆包语音合成 2.0。

只用 Python 标准库，不需要装任何包。生成的音频直接写进 BojiClub/Film/，
Xcode 里 Product › Clean Build Folder 后重新编译即可，代码和工程都不用改。

━━ 第一步：拿到 API Key（新版控制台，推荐）━━
  火山引擎控制台 › 豆包语音 › 语音合成大模型 › 开通服务 › API Key 管理 › 创建 API Key
  （用旧版控制台的话，拿应用详情页底部的 APP ID + Access Token 也行）

━━ 第二步：先试听，挑一个声音 ━━
  export VOLC_TTS_API_KEY=你的APIKey
  python3 scripts/make_film_voice_volc.py --audition
  → scripts/_voice_audition/ 里每个候选声音各两句（开场 + 夜里那句），听完挑一个。

━━ 第三步：正式生成 13 句 ━━
  python3 scripts/make_film_voice_volc.py --voice tianmeitaozi
  （--voice 填下面 VOICES 里的简称，或者直接填完整的 voice_type）

旧版控制台：
  export VOLC_TTS_APPID=你的APPID
  export VOLC_TTS_TOKEN=你的AccessToken

说明
  · 接口：V3 HTTP SSE 单向流式，Resource-Id = seed-tts-2.0（只能配 *_uranus_bigtts 的 2.0 音色）。
  · 2.0 音色不支持 SSML，停顿靠标点；每句的语气用官方的「语音指令」(additions.context_texts) 单独交代。
  · 取回原始 PCM，自己切掉首尾静音、量出精确时长；超过这句在片子里的上限，会自动加快一点语速重试。
  · 本机有 ffmpeg 就输出 .m4a（体积小），没有就输出 .wav（App 两种都能播）。
  · 同名的旧文件（比如之前 Azure 生成的 .mp3）会被替换掉，避免 App 读到旧的那一版。
  · 合成语音的使用以火山引擎服务协议为准，上线前在控制台确认你的账号可以商用。
"""
import argparse
import base64
import json
import os
import shutil
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
import wave

API_URL = "https://openspeech.bytedance.com/api/v3/tts/unidirectional/sse"
RESOURCE_ID = "seed-tts-2.0"
SAMPLE_RATE = 24000

HERE = os.path.dirname(os.path.abspath(__file__))
FILM_DIR = os.path.normpath(os.path.join(HERE, "..", "BojiClub", "Film"))
AUDITION_DIR = os.path.join(HERE, "_voice_audition")
EXTS = ("m4a", "mp3", "aac", "wav", "caf")

# 豆包语音合成 2.0 里适合这支片子的女声（甜、轻、像朋友，不像播音腔）。
VOICES = {
    "tianmeitaozi":     ("zh_female_tianmeitaozi_uranus_bigtts",     "甜美桃子：甜、软，最贴近「甜蜜一点」"),
    "tianmeixiaoyuan":  ("zh_female_tianmeixiaoyuan_uranus_bigtts",  "甜美小源：甜，更清亮一点"),
    "tianmeiyueyue":    ("zh_female_tianmeiyueyue_uranus_bigtts",    "甜美悦悦：甜，带笑感"),
    "linjianvhai":      ("zh_female_linjianvhai_uranus_bigtts",      "邻家女孩：自然、亲切，像朋友聊天"),
    "qingxinnvsheng":   ("zh_female_qingxinnvsheng_uranus_bigtts",   "清新女声：干净、年轻"),
    "shuangkuaisisi":   ("zh_female_shuangkuaisisi_uranus_bigtts",   "爽快思思：明快、有活力"),
}
DEFAULT_VOICE = "tianmeitaozi"

# 语气指令（官方「语音指令」：写成对她说的一句话，2.0 音色会照着调整情绪和语气）。
SWEET = "你可以用甜甜的、带着笑意的语气，轻快地说吗？"
WARM = "你可以用温柔、甜一点的语气，慢慢地说吗？"
BEAT = "你可以跟着节奏，干脆、带一点力量地说吗？两个词中间停一下。"
NIGHT = "现在是夜里，你可以用很温柔、很轻的语气，慢一点说吗？"
MOVED = "你可以用温柔又有点动情的语气，慢一点说吗？"
CHEER = "你可以用开心、肯定、带笑的语气说吗？结尾上扬一点。"

# (文件名, 文案, 语气指令, 语速[-50,100], 这一句在片子里最长能占几秒)
# 文案必须和 App 里的字幕一致（BojiDayFilmEngine181.swift → BojiFilmScript）。
LINES = [
    ("BojiFilm_vo01",          "嗨，欢迎来到薄肌。",           SWEET, 0,   2.6),
    ("BojiFilm_vo02",          "今天练什么，已经替你排好了。",   WARM,  0,   5.0),
    ("BojiFilm_vo03",          "早餐拍一张，剩下的交给我。",     SWEET, 0,   5.0),
    ("BojiFilm_vo04",          "举起……放下。",                BEAT,  -10, 5.0),
    ("BojiFilm_vo05",          "手表帮你数，耳机帮你看。",       SWEET, 0,   4.4),
    ("BojiFilm_vo06",          "今天的你，被认真写下来了。",     NIGHT, -10, 5.6),
    ("BojiFilm_vo07",          "每周一，看看自己走了多远。",     WARM,  -5,  4.6),
    ("BojiFilm_vo08_muscle",   "肌肉，一点点长出来。",          MOVED, -10, 5.2),
    ("BojiFilm_vo08_fatloss",  "身体，一天比一天轻。",          MOVED, -10, 5.2),
    ("BojiFilm_vo08_toning",   "线条，一点点出来。",            MOVED, -10, 5.2),
    ("BojiFilm_vo08_strength", "重量，一点点加上去。",          MOVED, -10, 5.2),
    ("BojiFilm_vo08_habit",    "练着练着，就成了习惯。",         MOVED, -10, 5.2),
    ("BojiFilm_vo09",          "从今天的第一组，开始吧。",       CHEER, 0,   3.4),
]
AUDITION_KEYS = ("BojiFilm_vo01", "BojiFilm_vo06")


# ───────────────────────── 接口 ─────────────────────────

class TTSError(Exception):
    pass


def auth_headers():
    key = os.environ.get("VOLC_TTS_API_KEY", "").strip()
    if key:
        return {"X-Api-Key": key}
    appid = os.environ.get("VOLC_TTS_APPID", "").strip()
    token = os.environ.get("VOLC_TTS_TOKEN", "").strip()
    if appid and token:
        return {"X-Api-App-Id": appid, "X-Api-Access-Key": token}
    print("请先设置 VOLC_TTS_API_KEY（新版控制台），或 VOLC_TTS_APPID + VOLC_TTS_TOKEN（旧版控制台）。见文件开头的说明。")
    sys.exit(1)


def hint_for(message):
    m = message or ""
    if "grant not found" in m:
        return "鉴权失败：API Key 填错了，或者把旧版的 Token 当成了 API Key。"
    if "permission denied" in m or "access denied" in m:
        return "这个音色还没授权：在控制台「语音合成大模型 › 音色管理」里开通它（或换一个已开通的音色）。"
    if "quota exceeded" in m:
        return "额度或并发用完了：去控制台看看试用额度 / 开通正式版。"
    return ""


def synthesize(text, speaker, instruction, speech_rate, headers):
    """调一次接口，返回 24kHz 单声道 16bit 的原始 PCM。"""
    additions = {}
    if instruction:
        additions["context_texts"] = [instruction]
    payload = {
        "user": {"uid": "bojiclub-film"},
        "req_params": {
            "text": text,
            "speaker": speaker,
            "audio_params": {"format": "pcm", "sample_rate": SAMPLE_RATE, "speech_rate": int(speech_rate)},
            # additions 是一个 JSON 字符串（官方文档里的类型是 jsonstring）。
            "additions": json.dumps(additions, ensure_ascii=False),
        },
    }
    req = urllib.request.Request(
        API_URL,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        method="POST",
        headers={
            "Content-Type": "application/json",
            "X-Api-Resource-Id": RESOURCE_ID,
            "X-Api-Request-Id": str(uuid.uuid4()),
            **headers,
        },
    )
    chunks = []
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            buffer = b""
            while True:
                block = resp.read(8192)
                if not block:
                    break
                buffer += block
                while b"\n" in buffer:
                    line, buffer = buffer.split(b"\n", 1)
                    line = line.strip()
                    if not line.startswith(b"data:"):
                        continue
                    try:
                        obj = json.loads(line[5:].strip())
                    except ValueError:
                        continue
                    code = obj.get("code", 0)
                    if code == 20000000:      # 会话结束
                        continue
                    if code != 0:
                        msg = obj.get("message", "")
                        raise TTSError(f"code={code} {msg} {hint_for(msg)}".strip())
                    data = obj.get("data")
                    if data:
                        chunks.append(base64.b64decode(data))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")
        raise TTSError(f"HTTP {e.code}: {body[:300]} {hint_for(body)}".strip())
    except urllib.error.URLError as e:
        raise TTSError(f"网络错误：{e.reason}")
    pcm = b"".join(chunks)
    if not pcm:
        raise TTSError("没有收到音频数据。")
    return pcm


# ───────────────────────── 音频处理 ─────────────────────────

def samples_of(pcm):
    n = len(pcm) // 2
    return list(struct.unpack("<%dh" % n, pcm[: n * 2]))


def trim(samples, threshold=400, keep_head=0.02, keep_tail=0.08):
    """切掉首尾静音：开头留 20ms，结尾留 80ms（让最后一个字自然收住）。"""
    loud = [i for i, s in enumerate(samples) if abs(s) > threshold]
    if not loud:
        return samples
    start = max(0, loud[0] - int(keep_head * SAMPLE_RATE))
    end = min(len(samples), loud[-1] + int(keep_tail * SAMPLE_RATE))
    out = samples[start:end]
    fade = min(len(out), int(0.01 * SAMPLE_RATE))      # 10ms 淡入淡出，避免咔哒声
    for i in range(fade):
        g = i / fade
        out[i] = int(out[i] * g)
        out[-1 - i] = int(out[-1 - i] * g)
    return out


def write_wav(path, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SAMPLE_RATE)
        w.writeframes(struct.pack("<%dh" % len(samples), *samples))


def remove_old(directory, name):
    for ext in EXTS:
        p = os.path.join(directory, f"{name}.{ext}")
        if os.path.exists(p):
            os.remove(p)


def save(directory, name, samples, ffmpeg):
    """有 ffmpeg 存成 .m4a，没有就存 .wav。返回最终路径。"""
    os.makedirs(directory, exist_ok=True)
    remove_old(directory, name)
    wav = os.path.join(directory, f"{name}.wav")
    write_wav(wav, samples)
    if not ffmpeg:
        return wav
    m4a = os.path.join(directory, f"{name}.m4a")
    try:
        subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-i", wav, "-c:a", "aac", "-b:a", "96k", "-f", "mp4", m4a], check=True)
        os.remove(wav)
        return m4a
    except (OSError, subprocess.CalledProcessError):
        return wav


def render_line(text, speaker, instruction, rate, limit, headers):
    """生成一句；超出时长上限就每次加快 10 档语速重试（最多到 +40）。"""
    tries = 0
    while True:
        samples = trim(samples_of(synthesize(text, speaker, instruction, rate, headers)))
        seconds = len(samples) / SAMPLE_RATE
        if seconds <= limit or rate >= 40 or tries >= 4:
            return samples, seconds, rate
        tries += 1
        rate += 10
        time.sleep(0.3)


def resolve_voice(value):
    if value in VOICES:
        return VOICES[value][0]
    return value


# ───────────────────────── 命令 ─────────────────────────

def audition(headers, ffmpeg):
    print(f"试听：每个候选声音生成两句 → {AUDITION_DIR}")
    picks = [l for l in LINES if l[0] in AUDITION_KEYS]
    for short, (speaker, desc) in VOICES.items():
        for name, text, instruction, rate, limit in picks:
            try:
                samples, seconds, _ = render_line(text, speaker, instruction, rate, limit + 3, headers)
                path = save(AUDITION_DIR, f"{short}_{name[-4:]}", samples, ffmpeg)
                print(f"  ✓ {desc:<24} {os.path.basename(path)}  {seconds:.1f}s")
            except TTSError as e:
                print(f"  ✗ {desc:<24} {e}")
            time.sleep(0.3)
    print("\n听完挑一个，再运行：python3 scripts/make_film_voice_volc.py --voice 简称")
    print("简称：" + " / ".join(VOICES.keys()))


def generate(speaker, headers, ffmpeg, only=None):
    print(f"声音：{speaker}\n输出：{FILM_DIR}")
    failed = 0
    for name, text, instruction, rate, limit in LINES:
        if only and name not in only:
            continue
        try:
            samples, seconds, used = render_line(text, speaker, instruction, rate, limit, headers)
            path = save(FILM_DIR, name, samples, ffmpeg)
            note = f"（语速自动调到 {used:+d}）" if used != rate else ""
            warn = "  ⚠️ 还是偏长，片子里会被下一句截掉一点" if seconds > limit else ""
            print(f"  ✓ {os.path.basename(path):<30} {seconds:.1f}s / 上限 {limit}s {note}{warn}")
        except TTSError as e:
            failed += 1
            print(f"  ✗ {name}: {e}")
        time.sleep(0.3)
    if failed:
        print(f"\n有 {failed} 句没生成，修好后可以只补这几句：--only BojiFilm_vo03,BojiFilm_vo05")
        sys.exit(1)
    print("\n完成。Xcode：Product › Clean Build Folder，然后重新运行。")


def main():
    parser = argparse.ArgumentParser(description="用火山引擎豆包语音 2.0 生成新手短片配音")
    parser.add_argument("--audition", action="store_true", help="每个候选声音生成两句试听，不改动工程")
    parser.add_argument("--voice", default=DEFAULT_VOICE, help="声音简称（见 VOICES）或完整 voice_type，默认 tianmeitaozi")
    parser.add_argument("--only", default="", help="只生成这几句，逗号分隔，例如 BojiFilm_vo01,BojiFilm_vo09")
    parser.add_argument("--list", action="store_true", help="列出候选声音")
    args = parser.parse_args()

    if args.list:
        for short, (speaker, desc) in VOICES.items():
            print(f"{short:<18} {desc}\n{'':<18} {speaker}")
        return
    headers = auth_headers()
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        print("（没找到 ffmpeg，输出 .wav。想要更小的 .m4a：brew install ffmpeg）")
    if args.audition:
        audition(headers, ffmpeg)
        return
    only = {s.strip() for s in args.only.split(",") if s.strip()} or None
    generate(resolve_voice(args.voice), headers, ffmpeg, only)


if __name__ == "__main__":
    main()
