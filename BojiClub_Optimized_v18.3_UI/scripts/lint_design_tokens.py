#!/usr/bin/env python3
"""BUILD196：设计体系 v3 检查（BUILD195 #12 的 v2 升级）。扫描 BojiClub/ 下的 Swift 文件。

规则（见 docs/BojiDesignSystem.md）：
  1. 颜色：材质 / 调色板文件以外不再新增 `Color(red:` 写死的颜色，用 BojiColor / BojiMaterial194 / BojiDS。
  2. 圆角（cornerRadius:）：只用 10 / 16 / 22 / 27 / 30（≤4 的细节元素不限；27 = 系统分组列表的圆角）。
  3. 字号（.system(size:)）：只用 11 / 13 / 15 / 17 / 22 / 28 / 34（≥36 的展示数字不限；按比例算的 `size * 0.3` 这类不查）。
  4. v3 新增：内容层不用 `.glassEffect(`（玻璃只给浮在内容上的控件，用 bojiControlGlass）；
     新文件不直接用 `.sheet(`（浏览 / 编辑页用 bojiPush）。这两条只对 BUILD196 起新写的文件（文件名含 196）强制。

历史代码里已有的写法记在 scripts/design_baseline.json 里（按文件、按规则计数）。
检查只看「比基线多出来的」：某个文件的违规数比基线多，就报错（返回 1），出包前必须清零。
某个文件改好了、数量变少，跑 `--update-baseline` 把基线降下来（只能降，不能升）。

用法：
  python3 scripts/lint_design_tokens.py                 # 检查
  python3 scripts/lint_design_tokens.py --report        # 列出每个文件的违规数（看进度）
  python3 scripts/lint_design_tokens.py --update-baseline
"""
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "BojiClub")
BASELINE = os.path.join(HERE, "design_baseline.json")
FONT_OK = {11, 13, 15, 17, 22, 28, 34}
RADIUS_OK = {10, 16, 22, 27, 30}
# 这些文件本身就是调色板 / 材质定义，允许写颜色。
COLOR_ALLOWED = {"DesignTokens.swift", "BojiMaterial194.swift", "BojiMuscleGlyph189.swift", "BojiDesignSystem195.swift", "BojiDesignSystem196.swift", "BojiThemeEngine.swift"}


def scan():
    counts = {}
    for name in sorted(os.listdir(ROOT)):
        if not name.endswith(".swift"):
            continue
        c = {"color": 0, "radius": 0, "font": 0, "glass": 0, "nested": 0}
        strict = "196" in name or "197" in name
        for line in open(os.path.join(ROOT, name), encoding="utf-8"):
            if line.strip().startswith("//"):
                continue
            if strict and ".glassEffect(" in line and "Design" not in name:
                c["glass"] += 1
            if strict and ".sheet(" in line:
                c["nested"] += 1
            if name not in COLOR_ALLOWED:
                c["color"] += len(re.findall(r"Color\(red:", line))
            for m in re.finditer(r"cornerRadius:\s*([\d.]+)\b(?!\s*[*/])", line):
                v = float(m.group(1))
                if v > 4 and v not in RADIUS_OK:
                    c["radius"] += 1
            for m in re.finditer(r"\.system\(size:\s*([\d.]+)\b(?!\s*[*/])", line):
                v = float(m.group(1))
                if v < 36 and v not in FONT_OK:
                    c["font"] += 1
        counts[name] = c
    return counts


def main():
    counts = scan()
    if "--report" in sys.argv:
        total = {"color": 0, "radius": 0, "font": 0, "glass": 0, "nested": 0}
        for name, c in sorted(counts.items(), key=lambda kv: -sum(kv[1].values())):
            if sum(c.values()):
                print(f"{name:42s} 颜色 {c['color']:4d}  圆角 {c['radius']:4d}  字号 {c['font']:4d}")
            for k in total:
                total[k] += c[k]
        print(f"合计：颜色 {total['color']}  圆角 {total['radius']}  字号 {total['font']}")
        return 0
    baseline = json.load(open(BASELINE, encoding="utf-8")) if os.path.exists(BASELINE) else {}
    if "--update-baseline" in sys.argv:
        merged = {}
        for name, c in counts.items():
            old = baseline.get(name)
            merged[name] = {k: (min(c[k], old.get(k, c[k])) if old else c[k]) for k in c}
        json.dump(merged, open(BASELINE, "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
        print("基线已更新（只降不升）")
        return 0
    problems = []
    labels = {"color": "写死的颜色", "radius": "圆角不在 10/16/22/27/30", "font": "字号不在 11/13/15/17/22/28/34",
              "glass": "内容层用了 .glassEffect（改用 bojiControlGlass）", "nested": "新文件里用了 .sheet（浏览 / 编辑页用 bojiPush；只有「一个输入马上回去」才用半屏）"}
    for name, c in counts.items():
        base = baseline.get(name, {"color": 0, "radius": 0, "font": 0, "glass": 0, "nested": 0})
        for k, v in c.items():
            if v > base.get(k, 0):
                problems.append(f"{name}: {labels[k]} 新增 {v - base.get(k, 0)} 处（基线 {base.get(k, 0)}，现在 {v}）")
    print("\n".join(problems) if problems else "设计规范检查通过（没有新增违规）")
    return 1 if problems else 0


# BUILD196：v2 → v3 换了圆角档位，基线用 `--rebase-v3` 按 v3 规则重算一次（只在升级规则时用）。
if "--rebase-v3" in sys.argv:
    json.dump(scan(), open(BASELINE, "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
    print("已按 v3 规则重算基线")
    sys.exit(0)


if __name__ == "__main__":
    sys.exit(main())
