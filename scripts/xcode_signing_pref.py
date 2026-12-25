#!/usr/bin/env python3
"""用 CFPreferences 写 Xcode 的签名证书偏好（defaults 命令的回退路径）。

用法: xcode_signing_pref.py <TEAM_ID>

defaults 命令如果因为参数解析问题写不进去，就用这里的 CFPreferences
写同一份偏好（同一个后端 cfprefsd），再由 build.sh 用 defaults read 校验。
"""

import sys


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: xcode_signing_pref.py <TEAM_ID>", file=sys.stderr)
        return 2
    team = sys.argv[1].strip()
    if not team:
        print("TEAM_ID 为空", file=sys.stderr)
        return 2

    try:
        from Foundation import (
            CFPreferencesCopyAppValue,
            CFPreferencesSetAppValue,
            CFPreferencesAppSynchronize,
        )
    except ImportError:
        print("没有可用的 Foundation(CFPreferences)，跳过", file=sys.stderr)
        return 3

    domain = "com.apple.dt.Xcode"

    def set_pref(key: str, value: str) -> None:
        current = CFPreferencesCopyAppValue(key, domain)
        table = dict(current) if isinstance(current, dict) else {}
        table[team] = value
        CFPreferencesSetAppValue(key, table, domain)
        CFPreferencesAppSynchronize(domain)

    set_pref("IDESigningCertificatePreferenceKey", "Apple Distribution")
    set_pref("IDEProvisioningTeamByIdentifier", team)
    print("ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())