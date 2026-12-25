#!/usr/bin/env bash
# 公共配置加载与工具函数
# 用法: source "$(dirname "$0")/common.sh"

set -euo pipefail

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPTS_DIR/.." && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$ROOT_DIR/config/ios-ship.env}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
ARCHIVE_PATH="$BUILD_DIR/App.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
LOG_DIR="$BUILD_DIR/logs"

log()  { printf '\033[1;34m[ship]\033[0m %s\n' "$*"; }
info() { printf '\033[0;36m[info]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

# 环境变量优先于配置文件；配置文件不存在时只依赖环境变量
load_config() {
  if [[ -f "$CONFIG_FILE" ]]; then
    local key value
    while IFS= read -r line || [[ -n "$line" ]]; do
      value="${line#*=}"
      key="${line%%=*}"
      [[ "$key" =~ ^[[:space:]]*# ]] && continue
      [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
      value="${value%$'\r'}"
      if [[ -z "${!key:-}" ]]; then
        export "$key=$value"
      fi
    done < "$CONFIG_FILE"
  fi

  : "${SCHEME:?SCHEME 未配置（config/ios-ship.env 或环境变量）}"
  : "${BUNDLE_ID:?BUNDLE_ID 未配置}"
  # TEAM_ID 可留空：自动签名时由 API Key 决定团队
  : "${CONFIGURATION:=Release}"
  if [[ -z "${TEAM_ID:-}" ]]; then
    warn "TEAM_ID 为空：不传 DEVELOPMENT_TEAM，由 API Key 决定签名团队"
  fi

  mkdir -p "$BUILD_DIR" "$EXPORT_DIR" "$LOG_DIR"
}

# 自动签名 / 上传需要的配置
require_signing_config() {
  : "${ASC_KEY_ID:?ASC_KEY_ID 未配置}"
  : "${ASC_ISSUER_ID:?ASC_ISSUER_ID 未配置}"
  : "${ASC_KEY_PATH:?ASC_KEY_PATH 未配置}"
  [[ -f "$ASC_KEY_PATH" ]] || die "找不到私钥文件: $ASC_KEY_PATH"
}

# 把 ASC 私钥放到 altool / iTMSTransporter / Xcode 都认的标准目录
install_asc_key() {
  local basename="AuthKey_$ASC_KEY_ID.p8"
  local dir
  for dir in "$HOME/.appstoreconnect/private_keys" "$HOME/.private_keys"; do
    mkdir -p "$dir"
    if [[ ! -f "$dir/$basename" ]]; then
      cp "$ASC_KEY_PATH" "$dir/$basename"
      chmod 600 "$dir/$basename"
    fi
  done
}

# 定位工程：project.yml 交给 XcodeGen，否则直接用现成的 workspace/project
detect_project() {
  local dir="${PROJECT_DIR:-$ROOT_DIR}"
  [[ -d "$dir" ]] || die "PROJECT_DIR 不存在: $dir"
  PROJECT_ROOT="$(cd "$dir" && pwd)"

  shopt -s nullglob
  if [[ -f "$PROJECT_ROOT/project.yml" ]]; then
    command -v xcodegen >/dev/null 2>&1 || die "需要 xcodegen（brew install xcodegen）来生成工程"
    log "XcodeGen 生成工程: $PROJECT_ROOT/project.yml"
    (cd "$PROJECT_ROOT" && xcodegen generate --quiet)
  fi

  local ws="" proj="" f
  for f in "$PROJECT_ROOT"/*.xcworkspace; do ws="$f"; break; done
  for f in "$PROJECT_ROOT"/*.xcodeproj; do proj="$f"; break; done
  shopt -u nullglob

  if [[ -n "$ws" ]]; then
    PROJECT_ARGS=(-workspace "$ws")
    PROJECT_LABEL="$ws"
  elif [[ -n "$proj" ]]; then
    PROJECT_ARGS=(-project "$proj")
    PROJECT_LABEL="$proj"
  else
    die "在 $PROJECT_ROOT 下找不到 .xcworkspace 或 .xcodeproj"
  fi
  log "工程: $PROJECT_LABEL / scheme: $SCHEME"
}

# 计算唯一 build number：取工程当前值与 App Store Connect 上已上传最大值 +1
resolve_build_number() {
  if [[ -n "${BUILD_NUMBER:-}" ]]; then
    log "使用指定的 build number: $BUILD_NUMBER"
    return
  fi
  local current="" latest=""
  current="$(python3 "$SCRIPTS_DIR/asc_client.py" project-build-number \
      --project-dir "$PROJECT_ROOT" --scheme "$SCHEME" 2>/dev/null || true)"
  latest="$(python3 "$SCRIPTS_DIR/asc_client.py" latest-build-number \
      --bundle-id "$BUNDLE_ID" 2>/dev/null || echo 0)"
  local n=$(( ${latest:-0} + 1 ))
  if [[ -n "$current" && "$current" =~ ^[0-9]+$ ]] && (( current >= n )); then
    n=$(( current + 1 ))
  fi
  BUILD_NUMBER="$n"
  log "build number: $BUILD_NUMBER (App Store Connect 最新: ${latest:-0}, 工程当前: ${current:-?})"
}
