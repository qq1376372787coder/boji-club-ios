#!/usr/bin/env bash
# 编译 + 导出 IPA（自动签名 + App Store Connect API Key）
# 用法: build.sh [archive|preview|check]
#   archive  默认：archive + exportArchive，产出 build/export/*.ipa
#   preview  模拟器编译（不签名），给 AI 迭代用
#   check    设备 SDK 编译校验（不签名不上传）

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

# ---------------------------------------------------------------- 签名策略
# CI 上（空钥匙串、无登录账号）的 Xcode 自动签名行为，和本机 Xcode 不一样：
#   * 工程里不写签名身份时，自动签名会解析成「开发证书」，于是去找
#     "iOS App Development provisioning profiles"，而团队 0 台注册设备，必然失败：
#       "Your team has no devices from which to generate a provisioning profile"
#   * 工程里写无条件形式的 CODE_SIGN_IDENTITY = "Apple Distribution" 时，
#     自动签名的解析结果仍然是 development，于是报冲突：
#       "X is automatically signed for development, but a conflicting code signing
#        identity Apple Distribution has been manually specified"
#
# 真正决定用哪种证书的字段是 **带 sdk 条件的那个**：
#   "CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Distribution";
# Xcode 模板默认写的是这个形式（GitHub 全库 1.8 万处），无条件形式只是给老版本用的。
# 只写无条件形式，Xcode 26 的自动签名解析不出来，就退回默认的开发证书。
#
# 所以这里不改仓库里的工程文件（用户本地 Xcode 还要用），而是在 CI 的临时工作区里
# 按变体临时改 pbxproj 再 archive：
#   sdk-identity   只写 sdk 条件形式（Xcode 模板的标准写法）
#   both-identity  两种形式都写（EhPanda / BlueWallet 的 CI 都这么写）
#   identity       只写无条件形式（旧写法）
#   no-identity    两种都不写（让 Xcode 完全自动决定）
# 各变体都在真正编译之前就能判定成败，失败的变体几乎不花时间。
#
# 之前踩过的坑（记在这里免得再犯）：
# 1) defaults 的参数带空格，整条命令必须写在同一行；行尾多一个反斜杠会被 bash
#    解析成「字面反斜杠」传进 defaults，defaults 报 Could not parse: "\" 后返回 1，
#    set -e 会直接中断整个构建。
# 2) IDEProvisioningTeamByIdentifier 是 Xcode 自己缓存已登录团队用的内部结构
#    （{ 团队ID = ( {teamID=…; teamName=…; isFreeProvisioningTeam=…;}, ) }），
#    往里塞字符串会让 Xcode 26 在读团队缓存时直接崩溃
#    （*** Terminating app due to uncaught exception 'NSInvalidArgumentException'）。
# 3) IDESigningCertificatePreferenceKey 这个键在 GitHub 全库代码里都搜不到，
#    并不是真实存在的偏好键，写了也没用，所以不再写。

PBXPROJ=""
for f in "$PROJECT_ROOT"/*.xcodeproj/project.pbxproj; do
  if [[ -f "$f" ]]; then PBXPROJ="$f"; break; fi
done
SIGN_MAP_FILE="${SIGN_MAP_FILE:-$ROOT_DIR/config/ios-sign.env}"
PBXPROJ_BACKUP="$BUILD_DIR/project.pbxproj.orig"
if [[ -n "$PBXPROJ" ]]; then
  cp "$PBXPROJ" "$PBXPROJ_BACKUP"
fi

apply_signing_variant() {
  local variant="$1"
  if [[ -z "$PBXPROJ" ]]; then
    warn "找不到 project.pbxproj，跳过签名变体处理"
    return 0
  fi
  cp "$PBXPROJ_BACKUP" "$PBXPROJ"
  case "$variant" in
    sdk-identity)
      LC_ALL=C sed -i.bak 's|CODE_SIGN_IDENTITY = "Apple Distribution";|"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Distribution";|g' "$PBXPROJ"
      log "签名变体 ${variant}: pbxproj 只保留 sdk 条件形式的 CODE_SIGN_IDENTITY"
      ;;
    both-identity)
      LC_ALL=C sed -i.bak 's|CODE_SIGN_IDENTITY = "Apple Distribution";|CODE_SIGN_IDENTITY = "Apple Distribution"; "CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Distribution";|g' "$PBXPROJ"
      log "签名变体 ${variant}: pbxproj 同时写两种形式的 CODE_SIGN_IDENTITY"
      ;;
    no-identity)
      LC_ALL=C sed -i.bak 's|CODE_SIGN_IDENTITY = "Apple Distribution"; ||g' "$PBXPROJ"
      log "签名变体 ${variant}: 已从 pbxproj 移除 CODE_SIGN_IDENTITY"
      ;;
    manual-style)
      # 手动签名：Xcode 不再做「自动 vs 手动」的冲突判定，
      # 而是直接用我们装进钥匙串的证书和描述文件。
      # SPM 包目标是它们自己工程里的，不受这个 pbxproj 影响。
      LC_ALL=C sed -i.bak 's|CODE_SIGN_STYLE = Automatic;|CODE_SIGN_STYLE = Manual;|g' "$PBXPROJ"
      # 手动签名必须同时有 CODE_SIGN_IDENTITY：
      # 工程里若没写（或者只写了 sdk 条件形式），Xcode 会退回去找
      # "iOS Development"，runner 钥匙串里没有这个证书，于是报
      # No signing certificate "iOS Development" found。
      # 先把已有的身份设置清干净（避免同一 target 出现重复键），
      # 再按 bundle id 统一补上身份 + 描述文件。
      LC_ALL=C sed -i.bak -E 's|"?CODE_SIGN_IDENTITY(\[[^]]*\])?"? = "[^"]*";[[:space:]]*||g' "$PBXPROJ"
      if [[ -f "$SIGN_MAP_FILE" ]]; then
        while IFS='|' read -r map_bundle map_profile || [[ -n "$map_bundle" ]]; do
          map_bundle="${map_bundle%%[[:space:]]*}"
          map_profile="${map_profile%$'\r'}"
          map_profile="${map_profile# }"
          map_profile="${map_profile% }"
          if [[ -z "$map_bundle" || "$map_bundle" == \#* ]]; then
            continue
          fi
          LC_ALL=C sed -i.bak "s|PRODUCT_BUNDLE_IDENTIFIER = $map_bundle;|PRODUCT_BUNDLE_IDENTIFIER = $map_bundle; CODE_SIGN_IDENTITY = \"Apple Distribution\"; PROVISIONING_PROFILE_SPECIFIER = \"$map_profile\";|g" "$PBXPROJ"
        done < "$SIGN_MAP_FILE"
      fi
      log "签名变体 ${variant}: pbxproj 改为手动签名并按 config/ios-sign.env 填描述文件"
      ;;
    manual-style-no-id)
      LC_ALL=C sed -i.bak \
        -e 's|CODE_SIGN_STYLE = Automatic;|CODE_SIGN_STYLE = Manual;|g' \
        -e 's|CODE_SIGN_IDENTITY = "Apple Distribution"; ||g' \
        "$PBXPROJ"
      log "签名变体 ${variant}: pbxproj 改为手动签名且不指定签名身份"
      ;;
    *)
      log "签名变体 ${variant}: 保留 pbxproj 里的 CODE_SIGN_IDENTITY"
      ;;
  esac
}



# bash 3.2（macOS 自带）下空数组展开会触发 unbound variable，用 ${arr[@]+...} 保护
# 默认不传 DEVELOPMENT_TEAM：工程 pbxproj 里已经写死团队（GYFUN6MZ9J），
# 命令行传会强加给 SPM 包目标（它们没有对应描述文件），会报
# "conflicting provisioning settings ... automatically signed for development"。
# 需要覆盖时才设 IOS_SHIP_PASS_TEAM=1。
teamFlags=()
HAS_TEAM_FLAGS=0
if [[ "${IOS_SHIP_PASS_TEAM:-0}" == "1" && -n "${TEAM_ID:-}" ]]; then
  teamFlags=(DEVELOPMENT_TEAM="$TEAM_ID")
  HAS_TEAM_FLAGS=1
  log "按 IOS_SHIP_PASS_TEAM=1 显式传 DEVELOPMENT_TEAM=$TEAM_ID"
fi

versionOverride=()
HAS_VERSION_OVERRIDE=0
if [[ -n "${MARKETING_VERSION:-}" ]]; then
  versionOverride=(MARKETING_VERSION="$MARKETING_VERSION")
  HAS_VERSION_OVERRIDE=1
  log "覆盖版本号: $MARKETING_VERSION"
fi

archive_cmd=(xcodebuild archive
  "${PROJECT_ARGS[@]}"
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  -destination 'generic/platform=iOS'
  -archivePath "$ARCHIVE_PATH"
  -allowProvisioningUpdates
  -authenticationKeyPath "$ASC_KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID")
if [[ "$HAS_TEAM_FLAGS" == "1" ]]; then
  archive_cmd+=("${teamFlags[@]}")
fi
# 注意：不要在命令行传 CODE_SIGN_STYLE。命令行设置的优先级高于 pbxproj，
# 传了会把 pbxproj 里的 Manual/Automatic 全部盖掉（手动签名变体就是这么失效的）。
archive_cmd+=(CURRENT_PROJECT_VERSION="$BUILD_NUMBER")
if [[ "$HAS_VERSION_OVERRIDE" == "1" ]]; then
  archive_cmd+=("${versionOverride[@]}")
fi

# ---------------------------------------------------------------- SPM 依赖预取
# GitHub 的 macOS runner 网络不稳定时，SPM 克隆依赖会失败：
#   curl: (56) Recv failure / Could not clone / Could not resolve package dependencies
# 这种错误往往在 archive 跑到一半才冒出来，编译的几分钟全白跑。
# 这里在 archive 之前先单独把依赖拉下来并重试，失败再退回让 archive 自己解析。
# 注意：不传 -derivedDataPath，跟 archive 用同一个默认 DerivedData，解析结果才能复用。
SPM_RESOLVE_ATTEMPTS="${SPM_RESOLVE_ATTEMPTS:-3}"
resolve_packages_with_retry() {
  local i=1
  while [[ $i -le $SPM_RESOLVE_ATTEMPTS ]]; do
    log "解析 SPM 依赖（第 $i/$SPM_RESOLVE_ATTEMPTS 次）"
    if xcodebuild "${PROJECT_ARGS[@]}" -scheme "$SCHEME" -resolvePackageDependencies 2>&1 | tee "$LOG_DIR/resolve.log"; then
      log "SPM 依赖解析完成"
      return 0
    fi
    warn "SPM 依赖解析失败（第 $i/$SPM_RESOLVE_ATTEMPTS 次），日志: $LOG_DIR/resolve.log"
    i=$((i + 1))
    if [[ $i -le $SPM_RESOLVE_ATTEMPTS ]]; then
      sleep 15
    fi
  done
  warn "SPM 依赖多次解析失败，仍继续尝试归档"
  return 0
}
resolve_packages_with_retry

SIGN_VARIANTS=("manual-style" "manual-style-no-id" "sdk-identity" "identity" "no-identity")

# 依赖下载类网络故障的特征串（命中才重试，避免把真正的编译错误重试一遍）
NETWORK_ERR_RE="Could not resolve package dependencies|Could not clone|Could not load package|couldn.t be downloaded|curl: \(56\)|Recv failure|Connection reset|TLS handshake|error: RPC failed"

ARCHIVE_OK=0
ARCHIVE_VARIANT=""
set -o pipefail
for variant in "${SIGN_VARIANTS[@]}"; do
  apply_signing_variant "$variant"
  rm -rf "$ARCHIVE_PATH"
  ARCHIVE_VARIANT="$variant"
  attempt=0
  max_attempts=2
  while :; do
    attempt=$((attempt + 1))
    log "archive（签名变体 ${variant}，第 ${attempt}/${max_attempts} 次）: scheme=$SCHEME build=$BUILD_NUMBER"
    if "${archive_cmd[@]}" 2>&1 | tee "$LOG_DIR/archive.log"; then
      ARCHIVE_OK=1
      break
    fi
    if grep -qE "conflicting provisioning settings|Terminating app due to uncaught exception|requires a development team|requires a provisioning profile|No signing certificate|Your team has no devices|Provisioning profile .* doesn.t" "$LOG_DIR/archive.log"; then
      warn "签名变体 ${variant} 失败，换下一种变体重试"
      break
    fi
    if [[ $attempt -lt $max_attempts ]] && grep -qE "$NETWORK_ERR_RE" "$LOG_DIR/archive.log"; then
      warn "归档失败原因是依赖网络抖动，重新解析 SPM 依赖后重试变体 ${variant}"
      resolve_packages_with_retry
      continue
    fi
    break
  done
  if [[ "$ARCHIVE_OK" == "1" ]]; then
    break
  fi
done
[[ "$ARCHIVE_OK" == "1" ]] || die "archive 失败（日志: $LOG_DIR/archive.log）"

# 导出用的 plist：手动签名变体要用「按 bundle id 指定描述文件」的写法
exportOptions="$BUILD_DIR/ExportOptions.plist"
exportOptionsTemplate="$ROOT_DIR/config/export.options.template.plist"
if [[ "${ARCHIVE_VARIANT:-}" == "manual-style" ]]; then
  exportOptionsTemplate="$ROOT_DIR/config/export.options.manual.plist"
fi
sed -e "s/__TEAM_ID__/$TEAM_ID/g" "$exportOptionsTemplate" > "$exportOptions"

[[ -d "$ARCHIVE_PATH" ]] || die "archive 失败，产物不存在（日志: $LOG_DIR/archive.log）"

log "导出 IPA"
rm -rf "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

exportBase=(-exportArchive
  -archivePath "$ARCHIVE_PATH"
  -exportOptionsPlist "$exportOptions"
  -exportPath "$EXPORT_DIR"
  -allowProvisioningUpdates)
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