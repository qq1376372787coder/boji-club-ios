#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
一键生成新手短片「薄肌的一天」的女声配音（微软 Azure 语音服务，神经网络女声）。

用法（在工程根目录）：
    export AZURE_SPEECH_KEY=你的密钥
    export AZURE_SPEECH_REGION=eastasia          # 你的语音资源所在区域
    python3 scripts/make_film_voice.py           # 默认「晓晓」
    VOICE=zh-CN-XiaoyiNeural python3 scripts/make_film_voice.py   # 换成更年轻甜一点的「晓伊」

生成的 13 个 mp3 直接写进 BojiClub/Film/，Xcode 里 Clean Build Folder 后重新编译即可。
只用 Python 标准库，不需要装任何包。

注意：商用前请确认你的 Azure 订阅允许把合成语音用在 App 内（标准神经语音按量付费、可商用）。
"""
import os
import sys
import time
import urllib.request
import urllib.error

KEY = os.environ.get("AZURE_SPEECH_KEY", "").strip()
REGION = os.environ.get("AZURE_SPEECH_REGION", "").strip()
VOICE = os.environ.get("VOICE", "zh-CN-XiaoxiaoNeural").strip()
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "BojiClub", "Film")

# (文件名, 文案, 风格, 风格强度, 语速, 音高, 最长秒数)
# 文案必须和 App 里的字幕一致（BojiDayFilmEngine181.swift → BojiFilmScript）。
# 「最长秒数」是这一句在片子里能占的时间，超过会被下一句截断。
LINES = [
    ("BojiFilm_vo01", "嗨，欢迎来到薄肌。", "cheerful", 1.1, "-2%", "+6%", 2.6),
    ("BojiFilm_vo02", "今天练什么，已经替你排好了。", "affectionate", 1.2, "-4%", "+4%", 5.0),
    ("BojiFilm_vo03", "早餐拍一张，剩下的交给我。", "affectionate", 1.3, "-2%", "+5%", 5.0),
    ("BojiFilm_vo04", "举起，<break time=\"320ms\"/>放下。", "cheerful", 1.0, "-10%", "+2%", 5.0),
    ("BojiFilm_vo05", "手表帮你数，耳机帮你看。", "cheerful", 1.2, "-2%", "+5%", 4.4),
    ("BojiFilm_vo06", "今天的你，<break time=\"200ms\"/>被认真写下来了。", "gentle", 1.2, "-8%", "+2%", 5.6),
    ("BojiFilm_vo07", "每周一，看看自己走了多远。", "affectionate", 1.1, "-4%", "+4%", 4.6),
    ("BojiFilm_vo08_muscle", "肌肉，<break time=\"200ms\"/>一点点长出来。", "affectionate", 1.3, "-8%", "+3%", 5.2),
    ("BojiFilm_vo08_fatloss", "身体，<break time=\"200ms\"/>一天比一天轻。", "affectionate", 1.3, "-8%", "+3%", 5.2),
    ("BojiFilm_vo08_toning", "线条，<break time=\"200ms\"/>一点点出来。", "affectionate", 1.3, "-8%", "+3%", 5.2),
    ("BojiFilm_vo08_strength", "重量，<break time=\"200ms\"/>一点点加上去。", "affectionate", 1.3, "-8%", "+3%", 5.2),
    ("BojiFilm_vo08_habit", "练着练着，<break time=\"200ms\"/>就成了习惯。", "affectionate", 1.3, "-8%", "+3%", 5.2),
    ("BojiFilm_vo09", "从今天的第一组，<break time=\"150ms\"/>开始吧。", "cheerful", 1.3, "-4%", "+6%", 3.4),
]


def ssml(text, style, degree, rate, pitch):
    return (
        '<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" '
        'xmlns:mstts="https://www.w3.org/2001/mstts" xml:lang="zh-CN">'
        f'<voice name="{VOICE}">'
        f'<mstts:express-as style="{style}" styledegree="{degree}">'
        f'<prosody rate="{rate}" pitch="{pitch}">{text}</prosody>'
        '</mstts:express-as></voice></speak>'
    )


def synth(name, body):
    url = f"https://{REGION}.tts.speech.microsoft.com/cognitiveservices/v1"
    req = urllib.request.Request(url, data=body.encode("utf-8"), method="POST", headers={
        "Ocp-Apim-Subscription-Key": KEY,
        "Content-Type": "application/ssml+xml",
        "X-Microsoft-OutputFormat": "audio-48khz-192kbitrate-mono-mp3",
        "User-Agent": "BojiClubFilmVoice",
    })
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = resp.read()
    path = os.path.join(OUT, name + ".mp3")
    with open(path, "wb") as f:
        f.write(data)
    return path, len(data)


def main():
    if not KEY or not REGION:
        print("请先设置 AZURE_SPEECH_KEY 和 AZURE_SPEECH_REGION（见文件开头的用法）。")
        sys.exit(1)
    os.makedirs(OUT, exist_ok=True)
    print(f"声音：{VOICE}  →  {os.path.abspath(OUT)}")
    for name, text, style, degree, rate, pitch, limit in LINES:
        try:
            path, size = synth(name, ssml(text, style, degree, rate, pitch))
            # 192kbps 单声道 ≈ 24KB/秒，用来粗估时长。
            seconds = size / 24000
            warn = "  ⚠️ 可能超时，建议把语速调快一点" if seconds > limit else ""
            print(f"✓ {name}.mp3  约 {seconds:.1f}s（上限 {limit}s）{warn}")
        except urllib.error.HTTPError as e:
            print(f"✗ {name}: HTTP {e.code} {e.reason}")
        except Exception as e:  # noqa: BLE001
            print(f"✗ {name}: {e}")
        time.sleep(0.3)
    print("完成。Xcode：Product › Clean Build Folder，然后重新运行。")


if __name__ == "__main__":
    main()
