#!/usr/bin/env bash
# 上传 IPA 到 App Store Connect（TestFlight）
# 优先 xcrun altool（Xcode 26 仍内置于 ContentDelivery.framework），失败回退 xcrun iTMSTransporter

set -euo pipefail
source "$(dirname "$0")/common.sh"
load_config
require_signing_config

IPA_PATH="${1:-}"
if [[ -z "$IPA_PATH" ]]; then
  shopt -s nullglob
  ipas=("$EXPORT_DIR"/*.ipa)
  shopt -u nullglob
  [[ ${#ipas[@]} -gt 0 ]] || die "没有找到 IPA，先跑 build.sh"
  IPA_PATH="${ipas[0]}"
fi
[[ -f "$IPA_PATH" ]] || die "IPA 不存在: $IPA_PATH"

install_asc_key

log "上传: $IPA_PATH"
set -o pipefail

# altool 在 Xcode 26 里仍然存在（ContentDelivery.framework 里的 altool 26.x），
# 它的上传参数是 -f。
if xcrun --find altool >/dev/null 2>&1; then
  log "使用 xcrun altool 上传"
  if xcrun altool --upload-app \
        -f "$IPA_PATH" \
        -t ios \
        --apiKey "$ASC_KEY_ID" \
        --apiIssuer "$ASC_ISSUER_ID" \
        --output-format json 2>&1 | tee "$LOG_DIR/upload-altool.log"; then
    log "altool 上传成功"
    exit 0
  fi
  warn "altool 上传失败，回退到 iTMSTransporter"
else
  warn "当前 Xcode 没有 altool，直接使用 iTMSTransporter"
fi

# Transporter 从 2026 起要求用 -assetFile（-f 已废弃）
if xcrun iTMSTransporter -m upload \
      -assetFile "$IPA_PATH" \
      --apiKey "$ASC_KEY_ID" \
      --apiIssuer "$ASC_ISSUER_ID" \
      -v detailed 2>&1 | tee "$LOG_DIR/upload-transporter.log"; then
  log "iTMSTransporter 上传完成"
  exit 0
fi

warn "-assetFile 不被支持，改用 -f 重试"
xcrun iTMSTransporter -m upload \
  -f "$IPA_PATH" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID" \
  -v detailed 2>&1 | tee "$LOG_DIR/upload-transporter-legacy.log"
log "iTMSTransporter 上传完成"