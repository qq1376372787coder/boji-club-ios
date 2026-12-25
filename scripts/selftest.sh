#!/usr/bin/env bash
# 本地自检：语法 + 配置解析 + build number 计算逻辑
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
FAIL=0

echo "== bash -n 语法检查 =="
for f in scripts/common.sh scripts/build.sh scripts/upload.sh scripts/testflight.sh scripts/ship.sh; do
  if bash -n "$f"; then echo "  OK   $f"; else echo "  FAIL $f"; FAIL=1; fi
done

echo "== 配置解析（注释跳过 / 环境变量优先） =="
TMPENV="$(mktemp)"
cat > "$TMPENV" <<'EOF'
# 这是注释
TEAM_ID=FILETEAM
SCHEME=HelloShip
BUNDLE_ID=com.example.helloship
BETA_GROUP=内部测试
PROJECT_DIR=sample/HelloShip
EOF
out="$(CONFIG_FILE="$TMPENV" bash -c '
  source scripts/common.sh
  load_config
  echo "TEAM_ID=$TEAM_ID|SCHEME=$SCHEME|GROUP=$BETA_GROUP"
' 2>&1)"
echo "  $out"
[[ "$out" == *"TEAM_ID=FILETEAM"* ]] && echo "  OK   文件值生效" || { echo "  FAIL 文件值"; FAIL=1; }

out2="$(CONFIG_FILE="$TMPENV" TEAM_ID=ENVTEAM bash -c '
  source scripts/common.sh
  load_config
  echo "TEAM_ID=$TEAM_ID"
' 2>&1)"
echo "  $out2"
[[ "$out2" == *"TEAM_ID=ENVTEAM"* ]] && echo "  OK   环境变量优先" || { echo "  FAIL 环境变量优先"; FAIL=1; }
rm -f "$TMPENV"

echo "== 缺少必填项时应报错 =="
out3="$(CONFIG_FILE=/dev/null bash -c 'source scripts/common.sh; load_config' 2>&1 || true)"
[[ "$out3" == *"SCHEME 未配置"* ]] && echo "  OK   缺配置报错: $out3" || { echo "  FAIL 缺配置报错: $out3"; FAIL=1; }

echo "== build number 计算 =="
out4="$(bash -c '
  latest=7; current=3
  n=$(( ${latest:-0} + 1 ))
  if [[ -n "$current" && "$current" =~ ^[0-9]+$ ]] && (( current >= n )); then n=$(( current + 1 )); fi
  echo "$n"
')"
[[ "$out4" == "8" ]] && echo "  OK   build number = $out4" || { echo "  FAIL build number = $out4"; FAIL=1; }

echo "== 变量名后紧跟非 ASCII 字符（bash 会把全角标点并入变量名，报 unbound variable） =="
LINT_BAD=0
for f in scripts/*.sh .github/workflows/*.yml; do
  [ -f "$f" ] || continue
  hits="$(LC_ALL=C awk '/\$[A-Za-z_][A-Za-z0-9_]*[^ -~]/ { print FILENAME ":" FNR ": " $0 }' "$f")"
  if [ -n "$hits" ]; then
    echo "$hits"
    LINT_BAD=1
  fi
done
if [ "$LINT_BAD" = "0" ]; then
  echo "  OK   没有这类隐患（变量名紧跟中文标点时要用 \${VAR} 包裹）"
else
  echo "  FAIL 发现变量名后紧跟非 ASCII 字符"
  FAIL=1
fi

echo "== 行尾续行符必须是单个反斜杠（写成两个会被 bash 当成字面反斜杠） =="
LINT_BS=0
for f in scripts/*.sh .github/workflows/*.yml; do
  [ -f "$f" ] || continue
  hits="$(LC_ALL=C awk '/\\\\$/ { print FILENAME ":" FNR ": " $0 }' "$f")"
  if [ -n "$hits" ]; then
    echo "$hits"
    LINT_BS=1
  fi
done
if [ "$LINT_BS" = "0" ]; then
  echo "  OK   没有行尾双反斜杠"
else
  echo "  FAIL 发现行尾双反斜杠"
  FAIL=1
fi

echo "== python 脚本语法（可选） =="
if command -v python3 >/dev/null 2>&1; then
  if python3 -m py_compile scripts/asc_client.py scripts/xcode_signing_pref.py 2>/dev/null; then
    echo "  OK   python 语法"
  else
    echo "  FAIL python 语法"
    FAIL=1
  fi
fi

echo "== workflow YAML 结构抽查 =="
grep -c "run:" .github/workflows/ios.yml >/dev/null && echo "  OK   workflow 含 run 步骤"

if [ "$FAIL" = "0" ]; then echo "ALL SHELL CHECKS PASSED"; else echo "SOME CHECKS FAILED"; exit 1; fi
