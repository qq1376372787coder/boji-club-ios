#!/usr/bin/env bash
# 一键链路：编译 → 上传 → 加入 TestFlight 群组
set -euo pipefail
source "$(dirname "$0")/common.sh"
load_config
require_signing_config

log "1/3 编译 + 导出"
bash "$SCRIPTS_DIR/build.sh" archive

[[ -f "$BUILD_DIR/metadata.env" ]] || die "缺少构建元信息: $BUILD_DIR/metadata.env"
# shellcheck disable=SC1091
source "$BUILD_DIR/metadata.env"

log "2/3 上传到 App Store Connect"
bash "$SCRIPTS_DIR/upload.sh" "$IPA_PATH"

if [[ -n "${BETA_GROUP:-}" ]]; then
  log "3/3 加入 TestFlight 群组: $BETA_GROUP"
  bash "$SCRIPTS_DIR/testflight.sh" "$MARKETING_VERSION" "$BUILD_NUMBER" "$BETA_GROUP"
else
  log "3/3 跳过分组（未设置 BETA_GROUP）"
fi

log "完成: $MARKETING_VERSION ($BUILD_NUMBER)"
