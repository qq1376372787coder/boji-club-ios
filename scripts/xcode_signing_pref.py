#!/usr/bin/env python3
"""用 CFPreferences 写 Xcode 的签名证书偏好（数组结构）。

用法: xcode_signing_pref.py <TEAM_ID>

写入 com.apple.dt.Xcode 的 IDESigningCertificatePreferenceKey:
    { <TEAM_ID>: ["Apple Distribution"] }

defaults 命令不好表达嵌套数组，所以用 CFPreferences 写（同一个后端 cfprefsd），
写完再由 build.sh 用 defaults read 校验。

注意：不要碰 IDEProvisioningTeamByIdentifier —— 那是 Xcode 自己缓存已登录
团队用的内部结构，往里塞字符串会让 Xcode 读团队缓存时直接崩溃。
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

    current = CFPreferencesCopyAppValue("IDESigningCertificatePreferenceKey", domain)
    table = dict(current) if isinstance(current, dict) else {}
    table[team] = ["Apple Distribution"]
    CFPreferencesSetAppValue("IDESigningCertificatePreferenceKey", table, domain)
    CFPreferencesAppSynchronize(domain)
    print("ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())