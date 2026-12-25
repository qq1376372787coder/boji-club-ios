#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
BUILD159 服务端补丁：让日报真正拿到「前两日 / 明日安排 / 近七日 / 目标」上下文。

只做两件事，**不改输出字段**（客户端仍在读 summary/training/nutrition/recovery）：
  1. 日报的 content 里带上 payload["_recent_context"]
  2. 提示词里插入「必须结合近期上下文」的新规则

为什么可以安全上线：输出 JSON 结构完全不变，旧客户端不受影响；
反过来，服务端没升级时，客户端多传的 _recent_context 也只是被忽略。

用法（在服务器上）：
    python3 apply_recent_context.py            # 应用
    python3 apply_recent_context.py --revert   # 回滚
"""
import os
import re
import shutil
import sys

TARGET = "/opt/bojiclub-ai/ai_core.py"
BACKUP = TARGET + ".bak-recent-context"

OLD_CONTENT = (
    '        content = canonical({"date": request["date"], '
    '**training_feedback.model_payload(payload), "数据口径": analysis_facts(request), '
    '"固定训练反馈": training_feedback.prompt_basis(payload)})'
)

NEW_CONTENT = (
    '        content = canonical({"date": request["date"], '
    '**training_feedback.model_payload(payload), "数据口径": analysis_facts(request), '
    '"固定训练反馈": training_feedback.prompt_basis(payload), '
    '"近期上下文": payload.get("_recent_context") or {}})'
)

# 原文第 4 条的结尾是「…。最后在 recovery 结尾给出明天 1–2 个轻松可落地的行动建议。」
# 这里用不带破折号的片段定位，避开 1–2 里的 en dash 编码差异。
ANCHOR = re.compile(r"最后在\s*recovery\s*结尾给出明天")

NEW_RULES = (
    "\n5. 「近期上下文」里有今天之外的信息，必须用起来，不要只复述今天："
    "前两天做了什么就顺着说（昨天练了腿，今天训练量就该收一收；昨天没练，今天补上要肯定）；"
    "「近七日」的训练天数与日均热量/蛋白用来判断节奏是否稳定，连续几天热量偏低要提醒，不要假装没看见；"
    "「体重趋势」只在两次以上测量时才谈方向，一次测量不谈趋势。\n"
    "6. 如果「明日安排」不为空，recovery 的结尾**必须**针对明天的具体动作给出提醒："
    "练哪几个部位、重量是加重还是维持、今天该补多少蛋白与睡多久；"
    "不要写「明天继续加油」这类空话。如果「明日安排」为空，就给一条明天随时可执行的建议，不要编造计划。\n"
    "7. "
)


def main():
    revert = "--revert" in sys.argv

    if revert:
        if not os.path.exists(BACKUP):
            print("没有找到备份，无法回滚:", BACKUP)
            return 1
        shutil.copy2(BACKUP, TARGET)
        print("已回滚:", TARGET)
        print("请重启服务: systemctl restart bojiclub-ai")
        return 0

    if not os.path.exists(TARGET):
        print("找不到目标文件:", TARGET)
        return 1

    with open(TARGET, "r", encoding="utf-8") as handle:
        source = handle.read()

    if "_recent_context" in source:
        print("已经打过补丁，跳过。")
        return 0

    if OLD_CONTENT not in source:
        print("没有匹配到日报 content 那一行，服务端版本可能不同。")
        print("需要匹配的内容：")
        print(OLD_CONTENT)
        return 2

    match = ANCHOR.search(source)
    if not match:
        print("没有匹配到提示词锚点，提示词可能已经被改过。")
        print("需要匹配：最后在 recovery 结尾给出明天")
        return 3

    shutil.copy2(TARGET, BACKUP)
    patched = source.replace(OLD_CONTENT, NEW_CONTENT, 1)
    patched = patched[:match.start()] + NEW_RULES + patched[match.start():]

    with open(TARGET, "w", encoding="utf-8") as handle:
        handle.write(patched)

    print("已打补丁:", TARGET)
    print("备份:", BACKUP)
    print("改动 2 处：content 带上 _recent_context；提示词新增第 5/6 条（原收尾句变第 7 条）。")
    print("上线前请先编译检查，再重启：")
    print("  python3 -m py_compile /opt/bojiclub-ai/ai_core.py")
    print("  systemctl restart bojiclub-ai")
    return 0


if __name__ == "__main__":
    sys.exit(main())
