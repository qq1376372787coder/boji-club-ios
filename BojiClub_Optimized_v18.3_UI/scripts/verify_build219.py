#!/usr/bin/env python3
"""Run BUILD219 checks against an available iPhone simulator on a Mac."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys


def destination(devices, requested=None, ios16=False):
    choices = []
    for runtime, group in devices.items():
        if ".iOS-" not in runtime:
            continue
        version = tuple(int(x) for x in runtime.split(".iOS-")[-1].split("-") if x.isdigit())
        if version < (16,) or (ios16 and version[0] != 16):
            continue
        for device in group:
            if not device.get("isAvailable", True) or not device["name"].startswith("iPhone"):
                continue
            if requested and device["udid"] != requested:
                continue
            choices.append((device.get("state") == "Booted", version, device["name"], device["udid"]))
    if not choices:
        raise SystemExit("未找到符合条件的 iPhone 模拟器。请在 Xcode 中安装 iOS 16 或更新的模拟器，并核对 UDID。")
    return max(choices)[-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--udid", help="iPhone simulator UDID")
    parser.add_argument("--all", action="store_true", help="Run all unit and UI tests in the BojiClub scheme")
    parser.add_argument("--ios16", action="store_true", help="Require an iOS 16 simulator")
    args = parser.parse_args()
    if sys.platform != "darwin" or not shutil.which("xcodebuild") or not shutil.which("xcrun"):
        raise SystemExit("请在已配置完整 Xcode 的 Mac 上运行。")
    root = Path(__file__).resolve().parents[1]
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    udid = destination(devices["devices"], args.udid, args.ios16)
    print("Simulator",udid,flush=True)
    jobs = [("BojiClub", None)] if args.all else [
        ("BojiClub-Unit128", "BojiClubTests/TrainingCalendarTests217"),
        ("BojiClub-Unit128", "BojiClubTests/DietFlowTests218"),
        ("BojiClub-Unit128", "BojiClubTests/DietCloudTests218"),
        ("BojiClub-Unit128", "BojiClubTests/CloudAIHealthTests202/testTokenHub219AttributionAndLegacy"),
        ("BojiClub-Unit128", "BojiClubTests/BojiBalanceCurveTests197"),
        ("BojiClub-Unit128", "BojiClubTests/Build185Tests/testDietOrderInsertsMacroTilesAfterHeader"),
        ("BojiClub", "BojiClubUITests/BojiClubUITests/testWorkbenchPack218"),
        ("BojiClub", "BojiClubUITests/BojiClubUITests/testDietWaterUndo218"),
        ("BojiClub", "BojiClubUITests/BojiClubUITests/testTrainingCalendarNavigation217"),
    ]
    for scheme in dict.fromkeys(pair[0] for pair in jobs):
        tests = [name for src, name in jobs if src == scheme and name]
        cmd = ["xcodebuild", "-project", "BojiClub.xcodeproj", "-scheme", scheme,
               "-destination", "platform=iOS Simulator,id=" + udid, "-parallel-testing-enabled", "NO"]
        cmd.extend("-only-testing:" + test for test in tests)
        print(" ".join(cmd + ["test"]), flush=True)
        subprocess.run(cmd + ["test"], cwd=root, check=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
