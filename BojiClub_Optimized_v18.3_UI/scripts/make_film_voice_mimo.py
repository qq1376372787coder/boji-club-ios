#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
新手短片「薄肌的一天」配音 —— 小米 MiMo-V2.5-TTS · 自定义音色版（两步）。

目标声音：三十岁左右、高知、清冷克制的女性；说标准普通话，带一点自然的台湾腔；
          语气认真、从容、有质感，像高端品牌广告的旁白；不甜、不嗲、不活泼。

为什么分两步
  · 「音色设计」(mimo-v2.5-tts-voicedesign) 每调用一次都会按描述「重新捏」一个声音，
    13 句分别设计会变成 13 个人。
  · 所以：第 1 步用音色设计捏出几个候选声音，你挑一个；
          第 2 步用「音色复刻」(mimo-v2.5-tts-voiceclone) 以这个声音为样本读完 13 句 —— 全程同一个人。

用法（只用 Python 标准库；Windows 用 python 或 py 代替 python3）
  设置 Key（不要写进代码 / 文件 / 日志）：
    macOS：            export MIMO_API_KEY=你的Key
    Windows PowerShell：$env:MIMO_API_KEY="你的Key"

  第 1 步 · 捏候选声音（默认 3 种描述 × 2 个 = 6 个候选），每个候选再用它读 3 句片子里的台词试听：
    python3 scripts/make_film_voice_mimo.py design
    → scripts/_voice_design/
        A1_ref.wav  A1_vo01.wav  A1_vo06.wav  A1_vo09.wav
        A2_ref.wav  …
        candidates.md     ← 每个候选用的描述
    听 *_vo01 / *_vo06 / *_vo09 挑一个（比如 B2），ref 是它的「声音样本」。

  第 2 步 · 用挑中的声音生成正式 13 句：
    python3 scripts/make_film_voice_mimo.py clone --ref scripts/_voice_design/B2_ref.wav
    只重做某几句：   --only BojiFilm_vo01,BojiFilm_vo06
    每句多要几版挑： --takes 3   （输出到 scripts/_voice_takes/，挑中的去掉 _takeN 放进 Film/）

  第 3 步 · 自检：
    python3 scripts/check_film_voice.py BojiClub/Film

说明
  · 接口：https://api.xiaomimimo.com/v1/chat/completions（OpenAI 兼容）。
    台词放 assistant 消息；音色描述 / 语气指令放 user 消息；复刻样本以 data:audio/wav;base64 放在 audio.voice。
  · 台湾腔：除了写在描述和指令里，台词前还会加官方风格标签 (台湾腔)。不想要标签用 --no-tag。
  · MiMo 没有语速参数：某句超过片子里的时长上限时，会在指令里要求「稍快一点」重试（最多 3 次，取最短那版）。
  · 自动切掉首尾静音、加 10ms 淡入淡出；输出 16bit 单声道 wav（交给 App 前我会统一响度）。
  · 免费额度、计费和商用授权以小米 MiMo 开放平台的协议为准。
"""
import argparse
import base64
import io
import json
import os
import struct
import sys
import time
import urllib.error
import urllib.request
import wave

API_URL = "https://api.xiaomimimo.com/v1/chat/completions"
MODEL_DESIGN = "mimo-v2.5-tts-voicedesign"
MODEL_CLONE = "mimo-v2.5-tts-voiceclone"

HERE = os.path.dirname(os.path.abspath(__file__))
FILM_DIR = os.path.normpath(os.path.join(HERE, "..", "BojiClub", "Film"))
DESIGN_DIR = os.path.join(HERE, "_voice_design")
TAKES_DIR = os.path.join(HERE, "_voice_takes")
EXTS = ("m4a", "mp3", "aac", "wav", "caf")

# ───────────────────────── 声音定义 ─────────────────────────

# 第 1 步用的音色描述（官方建议 1–4 句，写清性别年龄、音色质感、语气、语速；不写混响等后期词）。
DESIGNS = {
    "A": ("三十岁左右的女性，受过高等教育的职场精英，说标准普通话，带一点自然、不夸张的台湾腔，咬字轻柔清晰、尾音收得干净。"
          "音色偏低、温润、有质感，略带磁性，不甜不嗲。"
          "语气冷静、克制、认真，有距离感但不冷漠，像高端品牌广告的旁白，语速中等偏慢，停顿从容。"),
    "B": ("二十八九岁的女性，气质清冷、知性，像在台北工作的建筑师或策展人，普通话标准，带轻微的台湾口音，句尾自然放轻。"
          "声音干净、清透、偏薄，不带任何娇气。"
          "说话一本正经、不急不慢，每个字都很笃定，带着淡淡的高冷感。"),
    "C": ("三十出头的女性，像科技公司发布会上的产品旁白，普通话标准，带一点柔和的台湾腔。"
          "中低音区，音色丝滑醇厚、有空气感，非常稳。"
          "语调平稳认真、克制而高级，几乎不起伏，只在关键词上轻轻落重音，语速偏慢。"),
}
# 捏声音时让她读的样本文本（要和目标气质吻合，官方建议「合成文本贴合音色」）。约 10 秒。
REFERENCE_TEXT = ("我不太相信奇迹。我相信每天认真做完的那一组，认真吃下的那一餐。"
                  "身体不会骗人，它只会把你给它的，一点一点还给你。")

# 第 2 步每句都带的人设：保证 13 句是同一种状态。
PERSONA = ("你是一位三十岁左右、受过良好教育的女性，说标准普通话，带一点自然的台湾腔。"
           "语气冷静、克制、认真，像高端品牌广告的旁白；不甜、不嗲、不活泼、不夸张，不要播音腔。")
STYLE_TAG = "(台湾腔)"

# 每一句的语气（克制、认真的版本）。
HELLO = "这一句平静、从容地打招呼，不要兴奋，只带一点点笑意。"
FACT = "这一句像在陈述一件已经办妥的事，笃定、克制。"
EASY = "这一句轻描淡写、从容，像在说一件理所当然的小事。"
BEAT = "这一句低一点、稳一点，「举起」和「放下」之间停顿一下，像在提醒呼吸的节奏。"
CRISP = "这一句干练、清楚，语速中等。"
NIGHT = "现在是夜里，这一句更轻、更慢，带一点温度，但依然克制。"
STEADY = "这一句沉稳、认真，像在陪对方回头看。"
MOVED = "这一句认真、笃定，带一点克制的动情，慢一点。"
CLOSE = "这一句平静而坚定，结尾不要上扬，干净地收住。"
NAME = "注意：「薄肌」是 App 的名字（英文名 BOJI CLUB），读 bó jī，和「搏击」完全同音：「薄」读二声 bó，「肌」读一声 jī（平声，不要上扬）。"

# (文件名, 文案, 语气, 时长上限秒)。文案必须和 App 字幕一致（BojiDayFilmEngine181.swift → BojiFilmScript）。
LINES = [
    ("BojiFilm_vo01",          "嗨，欢迎来到薄肌。",            HELLO + NAME, 2.6),
    ("BojiFilm_vo02",          "今天练什么，已经替你排好了。",    FACT,   5.0),
    ("BojiFilm_vo03",          "早餐拍一张，剩下的交给我。",      EASY,   5.0),
    ("BojiFilm_vo04",          "举起……放下。",                 BEAT + "「举起」说完停满一秒，再说「放下」。", 5.0),
    ("BojiFilm_vo05",          "手表帮你数，耳机帮你看。",        CRISP,  4.4),
    ("BojiFilm_vo06",          "今天的你，被认真写下来了。",      NIGHT,  5.6),
    ("BojiFilm_vo07",          "每周一，看看自己走了多远。",      STEADY, 4.6),
    ("BojiFilm_vo08_muscle",   "肌肉，一点点长出来。",           MOVED + "「长出来」读 zhǎng chū lái，三个字都要清楚读出来，不要吞掉「来」。", 5.2),
    ("BojiFilm_vo08_fatloss",  "身体，一天比一天轻。",           MOVED,  5.2),
    ("BojiFilm_vo08_toning",   "线条，一点点出来。",             MOVED,  5.2),
    ("BojiFilm_vo08_strength", "重量，一点点加上去。",           MOVED,  5.2),
    ("BojiFilm_vo08_habit",    "练着练着，就成了习惯。",          MOVED + "「练」读 liàn（边音 l，练习的练），两个「练」都不要读成 niàn。", 5.2),
    ("BojiFilm_vo09",          "从今天的第一组，开始吧。",        CLOSE,  3.4),
]
PREVIEW_KEYS = ("BojiFilm_vo01", "BojiFilm_vo06", "BojiFilm_vo09")


# ───────────────────────── 接口 ─────────────────────────

class TTSError(Exception):
    pass


def api_key():
    key = os.environ.get("MIMO_API_KEY", "").strip()
    if not key:
        print("请先设置环境变量 MIMO_API_KEY（见文件开头），不要把 Key 写进代码。")
        sys.exit(1)
    return key


def hint_for(status, body):
    t = (body or "").lower()
    if status == 401 or "invalid api key" in t or "unauthorized" in t:
        return "Key 无效：检查 MIMO_API_KEY 是否完整、是否已被重置。"
    if status == 429 or "rate" in t:
        return "请求太快或额度用完：等一会儿再试。"
    if status == 402 or "balance" in t or "quota" in t or "余额" in t:
        return "余额 / 免费额度不足：去 MiMo 控制台确认。"
    if status == 404 or "model" in t:
        return "模型不可用：确认账号已开通 mimo-v2.5-tts-voicedesign / voiceclone。"
    return ""


def post(payload, key):
    req = urllib.request.Request(
        API_URL,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        method="POST",
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + key},
    )
    try:
        with urllib.request.urlopen(req, timeout=180) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")
        raise TTSError(f"HTTP {e.code}: {body[:300]} {hint_for(e.code, body)}".strip())
    except urllib.error.URLError as e:
        raise TTSError(f"网络错误：{e.reason}（开了代理的话，确认代理能访问 api.xiaomimimo.com）")


def audio_of(obj):
    try:
        return base64.b64decode(obj["choices"][0]["message"]["audio"]["data"])
    except (KeyError, IndexError, TypeError):
        raise TTSError("返回里没有音频：" + json.dumps(obj, ensure_ascii=False)[:300])


def design_voice(description, text, key):
    payload = {
        "model": MODEL_DESIGN,
        "messages": [{"role": "user", "content": description}, {"role": "assistant", "content": text}],
        "audio": {"format": "wav", "optimize_text_preview": False},
    }
    return decode_wav(audio_of(post(payload, key)))


def clone_line(ref_wav_bytes, text, instruction, key, tag=True):
    voice = "data:audio/wav;base64," + base64.b64encode(ref_wav_bytes).decode("ascii")
    payload = {
        "model": MODEL_CLONE,
        "messages": [
            {"role": "user", "content": PERSONA + instruction},
            {"role": "assistant", "content": (STYLE_TAG if tag else "") + text},
        ],
        "audio": {"format": "wav", "voice": voice},
    }
    return decode_wav(audio_of(post(payload, key)))


# ───────────────────────── 音频处理 ─────────────────────────

def decode_wav(raw):
    with wave.open(io.BytesIO(raw)) as w:
        rate, ch, width, frames = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.readframes(w.getnframes())
    if width != 2:
        raise TTSError(f"不支持的采样位深：{width * 8} bit")
    n = len(frames) // 2
    s = list(struct.unpack("<%dh" % n, frames[: n * 2]))
    if ch > 1:
        s = [sum(s[i:i + ch]) // ch for i in range(0, len(s) - ch + 1, ch)]
    return rate, s


def trim(rate, s, threshold=400, keep_head=0.02, keep_tail=0.08):
    loud = [i for i, v in enumerate(s) if abs(v) > threshold]
    if not loud:
        return s
    out = s[max(0, loud[0] - int(keep_head * rate)): min(len(s), loud[-1] + int(keep_tail * rate))]
    fade = min(len(out) // 2, int(0.01 * rate))
    for i in range(fade):
        g = i / fade
        out[i] = int(out[i] * g)
        out[-1 - i] = int(out[-1 - i] * g)
    return out


def wav_bytes(rate, s):
    b = io.BytesIO()
    with wave.open(b, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(struct.pack("<%dh" % len(s), *s))
    return b.getvalue()


def save(directory, name, rate, s):
    os.makedirs(directory, exist_ok=True)
    for ext in EXTS:
        p = os.path.join(directory, f"{name}.{ext}")
        if os.path.exists(p):
            os.remove(p)
    path = os.path.join(directory, f"{name}.wav")
    with open(path, "wb") as f:
        f.write(wav_bytes(rate, s))
    return path


def render_line(ref, text, instruction, limit, key, tag):
    """复刻一句；超出时长上限就要求稍快一点，最多重试 3 次，取最短那版。"""
    best, extra = None, ""
    for attempt in range(4):
        rate, s = clone_line(ref, text, instruction + extra, key, tag)
        s = trim(rate, s)
        sec = len(s) / rate
        if best is None or sec < best[2]:
            best = (rate, s, sec, attempt)
        if sec <= limit:
            break
        extra = f"语速稍快一点，整句控制在 {limit - 0.3:.1f} 秒以内，语气不变。"
        time.sleep(0.5)
    return best


# ───────────────────────── 命令 ─────────────────────────

def cmd_design(args, key):
    picks = [l for l in LINES if l[0] in PREVIEW_KEYS]
    which = [c.strip().upper() for c in args.styles.split(",") if c.strip()] or list(DESIGNS)
    md = ["# 候选声音\n", f"样本文本：{REFERENCE_TEXT}\n"]
    for code in which:
        if code not in DESIGNS:
            print(f"跳过未知描述 {code}（可选 {', '.join(DESIGNS)}）")
            continue
        md.append(f"\n## {code}\n{DESIGNS[code]}\n")
        for k in range(1, args.per + 1):
            label = f"{code}{k}"
            try:
                rate, s = design_voice(DESIGNS[code], REFERENCE_TEXT, key)
                s = trim(rate, s)
                save(DESIGN_DIR, f"{label}_ref", rate, s)
                print(f"  ✓ {label}_ref.wav  {len(s) / rate:.1f}s")
                md.append(f"- {label}：{label}_ref.wav（{len(s) / rate:.1f}s）")
                ref = wav_bytes(rate, s)
                for name, text, instr, limit in picks:
                    try:
                        r2, s2, sec, _ = render_line(ref, text, instr, limit + 3, key, not args.no_tag)
                        save(DESIGN_DIR, f"{label}_{name[-4:]}", r2, s2)
                        print(f"      ✓ {label}_{name[-4:]}.wav  {sec:.1f}s")
                    except TTSError as e:
                        print(f"      ✗ {label}_{name[-4:]}: {e}")
                    time.sleep(0.5)
            except TTSError as e:
                print(f"  ✗ {label}: {e}")
            time.sleep(0.5)
    with open(os.path.join(DESIGN_DIR, "candidates.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md) + "\n")
    print(f"\n候选都在 {DESIGN_DIR}。听 *_vo01 / *_vo06 / *_vo09 挑一个，然后：")
    print("  python3 scripts/make_film_voice_mimo.py clone --ref scripts/_voice_design/<候选>_ref.wav")


def cmd_clone(args, key):
    if not args.ref or not os.path.exists(args.ref):
        print("请用 --ref 指定第 1 步挑中的样本，例如 scripts/_voice_design/B2_ref.wav")
        sys.exit(1)
    with open(args.ref, "rb") as f:
        raw = f.read()
    rate, s = decode_wav(raw)                     # 统一成 16bit 单声道再上传
    ref = wav_bytes(rate, s)
    if len(base64.b64encode(ref)) > 10 * 1024 * 1024:
        print("样本太大（Base64 后超过 10MB），换一个短一点的样本。")
        sys.exit(1)
    only = {x.strip() for x in args.only.split(",") if x.strip()} or None
    takes = max(1, min(5, args.takes))
    target = FILM_DIR if takes == 1 else TAKES_DIR
    print(f"声音样本：{args.ref}\n输出：{target}")
    failed = 0
    for name, text, instr, limit in LINES:
        if only and name not in only:
            continue
        for t in range(1, takes + 1):
            label = name if takes == 1 else f"{name}_take{t}"
            try:
                r2, s2, sec, attempt = render_line(ref, text, instr, limit, key, not args.no_tag)
                path = save(target, label, r2, s2)
                note = f"（第 {attempt + 1} 次才压进时长）" if attempt else ""
                warn = "  ⚠️ 仍偏长" if sec > limit else ""
                print(f"  ✓ {os.path.basename(path):<34} {sec:.1f}s / 上限 {limit}s {note}{warn}")
            except TTSError as e:
                failed += 1
                print(f"  ✗ {label}: {e}")
            time.sleep(0.5)
    if failed:
        print(f"\n有 {failed} 句没生成，可以用 --only 补这几句。")
        sys.exit(1)
    print("\n完成。下一步：python3 scripts/check_film_voice.py BojiClub/Film")


def main():
    p = argparse.ArgumentParser(description="MiMo 自定义音色：先设计候选声音，再复刻生成 13 句")
    sub = p.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("design", help="第 1 步：按描述捏候选声音，并用每个候选读 3 句试听")
    d.add_argument("--styles", default="A,B,C", help="用哪几种描述，默认 A,B,C")
    d.add_argument("--per", type=int, default=2, help="每种描述捏几个候选，默认 2")
    d.add_argument("--no-tag", action="store_true", help="台词前不加 (台湾腔) 标签")
    c = sub.add_parser("clone", help="第 2 步：用挑中的样本生成 13 句")
    c.add_argument("--ref", required=True, help="第 1 步挑中的 *_ref.wav")
    c.add_argument("--only", default="", help="只生成这几句，逗号分隔")
    c.add_argument("--takes", type=int, default=1, help="每句生成几个版本（>1 时输出到 scripts/_voice_takes/）")
    c.add_argument("--no-tag", action="store_true", help="台词前不加 (台湾腔) 标签")
    args = p.parse_args()
    key = api_key()
    if args.cmd == "design":
        args.per = max(1, min(4, args.per))
        cmd_design(args, key)
    else:
        cmd_clone(args, key)


if __name__ == "__main__":
    main()
