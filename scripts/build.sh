#!/usr/bin/env bash
# 编译 + 导出 IPA（自动签名 + App Store Connect API Key）
# 用法: build.sh [archive|preview]
#   archive  默认：archive + exportArchive，产出 build/export/*.ipa
#   preview  模拟器编译（不签名），给 AI 迭代用

set -euo pipefail
source "$(dirname "$0")/common.sh"

MODE="${1:-archive}"
load_config
detect_project

show_signing_settings() {
  log "Xcode 解析出的签名设置（${SCHEME} / ${CONFIGURATION}）:"
  xcodebuild "${PROJECT_ARGS[@]}" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -showBuildSettings 2>/dev/null \
    | grep -E '(^| )TARGET_NAME = |CODE_SIGN_IDENTITY|CODE_SIGN_STYLE|PROVISIONING_PROFILE|DEVELOPMENT_TEAM|PRODUCT_BUNDLE_IDENTIFIER|CODE_SIGN_ENTITLEMENTS' \
    | head -40 || true
}

if [[ "$MODE" == "check" ]]; then
  show_signing_settings
  log "设备 SDK 编译校验（配置 ${CONFIGURATION}，不签名不上传）"
  set -o pipefail
  xcodebuild build \
    "${PROJECT_ARGS[@]}" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    2>&1 | tee "$LOG_DIR/check.log"
  log "编译校验通过（日志: $LOG_DIR/check.log）"
  exit 0
fi

if [[ "$MODE" == "preview" ]]; then
  log "模拟器预览编译（不签名、不上传）"
  set -o pipefail
  xcodebuild build \
    "${PROJECT_ARGS[@]}" \
    -scheme "$SCHEME" \
    -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    CODE_SIGNING_ALLOWED=NO \
    2>&1 | tee "$LOG_DIR/preview.log"
  log "预览产物目录: $BUILD_DIR/DerivedData/Build/Products"
  exit 0
fi

require_signing_config
install_asc_key
resolve_build_number

# CI 上没有登录 Apple ID，Xcode 的「签名证书」偏好默认是 Apple Development，
# 自动签名就会去找需要设备列表的开发描述文件；团队没注册设备时会报
# "Your team has no devices from which to generate a provisioning profile"。
# 显式告诉 Xcode 这个团队用发布证书，archive 才会走 App Store 分发描述文件。
#
# 注意：defaults 的参数带空格，整条命令必须写在同一行；
# 行尾多一个反斜杠会被 bash 解析成「字面反斜杠」传进 defaults，
# defaults 报 Could not parse: "\" 后返回 1，set -e 会直接中断整个构建。
configure_signing_preferences() {
  local team="${TEAM_ID:-}"
  if [[ -z "$team" ]]; then
    warn "TEAM_ID 为空，跳过 Xcode 签名证书偏好设置"
    return 0
  fi

  defaults write com.apple.dt.Xcode IDESigningCertificatePreferenceKey -dict-add "$team" "Apple Distribution" >/dev/null 2>&1 || true
  defaults write com.apple.dt.Xcode IDEProvisioningTeamByIdentifier -dict-add "$team" "$team" >/dev/null 2>&1 || true

  local cert_pref=""
  cert_pref="$(defaults read com.apple.dt.Xcode IDESigningCertificatePreferenceKey 2>/dev/null || true)"

  if [[ -z "$cert_pref" ]]; then
    # 回退路径：用 CFPreferences 写（与 defaults 同一后端）
    python3 "$SCRIPTS_DIR/xcode_signing_pref.py" "$team" >/dev/null 2>&1 || true
    cert_pref="$(defaults read com.apple.dt.Xcode IDESigningCertificatePreferenceKey 2>/dev/null || true)"
  fi

  if [[ -n "$cert_pref" ]]; then
    log "Xcode 签名证书偏好: $cert_pref"
  else
    warn "Xcode 签名证书偏好未写入成功，Xcode 可能仍按 Apple Development 自动签名"
  fi
  log "Xcode 签名团队偏好: $(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null || echo '未设置')"
}
configure_signing_preferences

exportOptions="$BUILD_DIR/ExportOptions.plist"
sed -e "s/__TEAM_ID__/$TEAM_ID/g" \
    "$ROOT_DIR/config/export.options.template.plist" > "$exportOptions"

# bash 3.2（macOS 自带）下空数组展开会触发 unbound variable，用 ${arr[@]+...} 保护
# 默认不传 DEVELOPMENT_TEAM：工程 pbxproj 里已经写死团队（GYFUN6MZ9J），
# 命令行传会强加给 SPM 包目标（它们没有对应描述文件），会报
# "conflicting provisioning settings ... automatically signed for development"。
# 需要覆盖时才设 IOS_SHIP_PASS_TEAM=1。
teamFlags=()
if [[ "${IOS_SHIP_PASS_TEAM:-0}" == "1" && -n "${TEAM_ID:-}" ]]; then
  teamFlags=(DEVELOPMENT_TEAM="$TEAM_ID")
  log "按 IOS_SHIP_PASS_TEAM=1 显式传 DEVELOPMENT_TEAM=$TEAM_ID"
fi

versionOverride=()
if [[ -n "${MARKETING_VERSION:-}" ]]; then
  versionOverride=(MARKETING_VERSION="$MARKETING_VERSION")
  log "覆盖版本号: $MARKETING_VERSION"
fi

log "archive: scheme=$SCHEME build=$BUILD_NUMBER"
set -o pipefail
xcodebuild archive \
  "${PROJECT_ARGS[@]}" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  ${teamFlags[@]+"${teamFlags[@]}"} \
  CODE_SIGN_STYLE=Automatic \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  ${versionOverride[@]+"${versionOverride[@]}"} \
  2>&1 | tee "$LOG_DIR/archive.log"

[[ -d "$ARCHIVE_PATH" ]] || die "archive 失败，产物不存在（日志: $LOG_DIR/archive.log）"

log "导出 IPA"
rm -rf "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

exportBase=(-exportArchive
  -archivePath "$ARCHIVE_PATH"
  -exportOptionsPlist "$exportOptions"
  -exportPath "$EXPORT_DIR")
authFlags=(-authenticationKeyPath "$ASC_KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID")

if xcodebuild "${exportBase[@]}" "${authFlags[@]}" 2>&1 | tee "$LOG_DIR/export.log"; then
  log "导出完成（带 API Key 参数）"
else
  warn "带鉴权参数导出失败，改用 ~/.appstoreconnect/private_keys 里的密钥重试"
  xcodebuild "${exportBase[@]}" 2>&1 | tee "$LOG_DIR/export-fallback.log"
fi

shopt -s nullglob
ipas=("$EXPORT_DIR"/*.ipa)
apps=("$ARCHIVE_PATH"/Products/Applications/*.app)
shopt -u nullglob
[[ ${#ipas[@]} -gt 0 ]] || die "导出失败，没有生成 IPA（日志: $LOG_DIR/export.log）"

IPA_PATH="${ipas[0]}"

# 从 archive 里读回真实版本号/构建号（比传参可靠）
ARCHIVED_VERSION=""
ARCHIVED_BUILD=""
if [[ ${#apps[@]} -gt 0 ]]; then
  plist="${apps[0]}/Info.plist"
  ARCHIVED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true)"
  ARCHIVED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null || true)"
fi
FINAL_VERSION="${ARCHIVED_VERSION:-${MARKETING_VERSION:-1.0.0}}"
FINAL_BUILD="${ARCHIVED_BUILD:-${BUILD_NUMBER:-1}}"

cat > "$BUILD_DIR/metadata.env" <<EOF
MARKETING_VERSION="$FINAL_VERSION"
BUILD_NUMBER="$FINAL_BUILD"
IPA_PATH="$IPA_PATH"
EOF

printf 'IPA_PATH=%s\n' "$IPA_PATH"
printf 'MARKETING_VERSION=%s\n' "$FINAL_VERSION"
printf 'BUILD_NUMBER=%s\n' "$FINAL_BUILD"
log "IPA: $IPA_PATH ($FINAL_VERSION / $FINAL_BUILD)"
