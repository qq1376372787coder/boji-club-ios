#!/bin/bash
# 用法：在 macOS 工程根目录运行 bash scripts/verify_ios16.sh
# 不更改签名设置或部署目标，不上传构建产物。
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]] || ! xcrun --find xcodebuild >/dev/null 2>&1; then
    echo '请在安装了 Xcode 的 Mac 上运行。' >&2
    exit 1
fi
build_dir="$(mktemp -d -t BojiClubCheck)"
echo "构建目录 $build_dir"
xcodebuild -project BojiClub.xcodeproj -scheme BojiClub -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$build_dir" \
    CODE_SIGNING_ALLOWED=NO build
app="$build_dir/Build/Products/Release-iphoneos/BojiClub.app"
check_version() {
    local bundle="$1" expected="$2" actual
    if [[ ! -f "$bundle/Info.plist" ]]; then
        echo "缺少构建产物 $bundle" >&2
        return 1
    fi
    actual="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$bundle/Info.plist")"
    echo "$(basename "$bundle") 最低版本 $actual"
    if [[ "$actual" != "$expected" && "$actual" != "$expected.0" ]]; then
        echo "预期最低版本为 $expected" >&2
        return 1
    fi
}
check_version "$app" 16.0
check_version "$app/PlugIns/BojiClubWidget.appex" 16.0
check_version "$app/Watch/BojiClubWatch.app" 9.0
echo '构建和最低版本检查通过。仍需在设备上验证界面、运动记录和跨设备同步。'
