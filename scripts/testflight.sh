#!/usr/bin/env bash
# 把新构建加入 TestFlight 群组并回报状态
# 用法: testflight.sh <marketing_version> <build_number> [group_name]

set -euo pipefail
source "$(dirname "$0")/common.sh"
load_config
require_signing_config

VERSION="${1:?用法: testflight.sh <marketing_version> <build_number> [group_name]}"
BUILD="${2:?用法: testflight.sh <marketing_version> <build_number> [group_name]}"
GROUP="${3:-${BETA_GROUP:-}}"

if [[ -z "$GROUP" ]]; then
  log "未指定 TestFlight 群组：构建已上传但未分组"
  exit 0
fi

log "查找构建 $VERSION ($BUILD) 并加入群组: $GROUP"
RESULT="$(python3 "$SCRIPTS_DIR/asc_client.py" add-build \
  --bundle-id "$BUNDLE_ID" \
  --group "$GROUP" \
  --version "$VERSION" \
  --build "$BUILD" \
  --wait "${WAIT_SECONDS:-900}")"
echo "$RESULT"

log "群组内构建状态:"
python3 "$SCRIPTS_DIR/asc_client.py" group-builds \
  --bundle-id "$BUNDLE_ID" \
  --group "$GROUP"
