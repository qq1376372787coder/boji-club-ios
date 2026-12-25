#!/usr/bin/env bash
# 上传 IPA 到 App Store Connect（TestFlight）
# 优先 xcrun altool（Apple 已弃用但仍可用），失败自动回退 xcrun iTMSTransporter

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
if xcrun altool --upload-app \
      -f "$IPA_PATH" \
      -t ios \
      --apiKey "$ASC_KEY_ID" \
      --apiIssuer "$ASC_ISSUER_ID" \
      --output-format json 2>&1 | tee "$LOG_DIR/upload.log"; then
  log "altool 上传成功"
  exit 0
fi

warn "altool 上传失败，回退到 iTMSTransporter"
xcrun iTMSTransporter -m upload \
  -f "$IPA_PATH" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID" \
  -v detailed 2>&1 | tee "$LOG_DIR/upload-transporter.log"
log "iTMSTransporter 上传成功"
