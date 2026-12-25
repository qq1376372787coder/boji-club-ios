#!/usr/bin/env bash
# 安装 CI 用的签名材料：把分发证书 .p12 导入临时钥匙串，把 App Store 描述文件
# 放到 Xcode 会去找的位置。
#
# 需要的仓库 Secret：
#   IOS_SIGN_P12_B64        分发证书 .p12（base64）
#   IOS_SIGN_P12_PASSWORD   .p12 密码
#   IOS_SIGN_PROFILE_APP    com.bojiclub.app.dev 的 App Store 描述文件（base64）
#   IOS_SIGN_PROFILE_WIDGET com.bojiclub.app.dev.widget 的描述文件（base64）
#   IOS_SIGN_PROFILE_WATCH  com.bojiclub.app.dev.watchkitapp 的描述文件（base64）
#
# 为什么必须手动签名：
# CI runner 的钥匙串是空的，Xcode 的自动签名只会解析成「开发证书」，
# 而团队没有注册任何设备，于是必然失败：
#   "Your team has no devices from which to generate a provisioning profile"
# 手动签名时 Xcode 直接用我们装进去的证书和描述文件，不做自动解析。

set -euo pipefail
source "$(dirname "$0")/common.sh"
load_config

: "${IOS_SIGN_P12_B64:?缺少仓库 Secret IOS_SIGN_P12_B64}"
: "${IOS_SIGN_P12_PASSWORD:?缺少仓库 Secret IOS_SIGN_P12_PASSWORD}"
: "${IOS_SIGN_PROFILE_APP:?缺少仓库 Secret IOS_SIGN_PROFILE_APP}"
: "${IOS_SIGN_PROFILE_WIDGET:?缺少仓库 Secret IOS_SIGN_PROFILE_WIDGET}"
: "${IOS_SIGN_PROFILE_WATCH:?缺少仓库 Secret IOS_SIGN_PROFILE_WATCH}"

WORK="$BUILD_DIR/signing"
mkdir -p "$WORK"

KEYCHAIN="$WORK/signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -base64 24)"

security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"

printf '%s' "$IOS_SIGN_P12_B64" | base64 --decode > "$WORK/dist.p12"
security import "$WORK/dist.p12" -k "$KEYCHAIN" -P "$IOS_SIGN_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
# 让 codesign 在无交互的情况下也能访问私钥
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

ORIGINAL_KEYCHAINS="$(security list-keychains -d user | tr -d '"')"
# shellcheck disable=SC2086
security list-keychains -d user -s "$KEYCHAIN" $ORIGINAL_KEYCHAINS
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"

log "钥匙串里的签名身份:"
security find-identity -v -p codesigning "$KEYCHAIN"

# 描述文件：Xcode 16+ 读 ~/Library/Developer/Xcode/UserData/Provisioning Profiles，
# 更老的版本读 ~/Library/MobileDevice/Provisioning Profiles，两处都放一份。
install_profile() {
  local b64="$1"
  local label="$2"
  local file="$WORK/$label.mobileprovision"
  local plist="$WORK/$label.plist"
  printf '%s' "$b64" | base64 --decode > "$file"
  security cms -D -i "$file" > "$plist" 2>/dev/null
  local uuid
  uuid="$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$plist" 2>/dev/null || true)"
  local name
  name="$(/usr/libexec/PlistBuddy -c 'Print :Name' "$plist" 2>/dev/null || true)"
  if [[ -z "$uuid" ]]; then
    die "描述文件 $label 解析失败（拿不到 UUID）"
  fi
  local dir
  for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
    mkdir -p "$dir"
    cp "$file" "$dir/$uuid.mobileprovision"
  done
  log "描述文件已安装: $label  name=$name  uuid=$uuid"
  echo "$label|$name|$uuid"
}

: > "$BUILD_DIR/signing.env"
for spec in "APP:$IOS_SIGN_PROFILE_APP" "WIDGET:$IOS_SIGN_PROFILE_WIDGET" "WATCH:$IOS_SIGN_PROFILE_WATCH"; do
  label="${spec%%:*}"
  value="${spec#*:}"
  install_profile "$value" "$label" >> "$BUILD_DIR/signing.env"
done

log "签名材料安装完成"