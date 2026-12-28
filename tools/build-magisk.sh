#!/bin/sh
# 打包 Magisk 模块 zip
# 用法: sh tools/build-magisk.sh   →  dist/Fnn-<version>.zip
set -e

ROOT=$(cd "$(dirname "$0")/.." && pwd)
VER=$(sed -n 's/^version=//p' "$ROOT/magisk/module.prop" | head -1 | tr -d ' \r\n')
OUT="$ROOT/dist/Fnn-${VER}.zip"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$ROOT/dist" "$STAGE"

cd "$ROOT"
cp -r sched daemon.sh lib platforms profiles bin README.md README_EN.md LICENSE "$STAGE/"
cp magisk/module.prop magisk/customize.sh magisk/service.sh magisk/uninstall.sh "$STAGE/"
# 模块内置 WebUI（KernelSU / APatch 会在模块页自动显示入口）
cp -r magisk/webroot "$STAGE/webroot"

chmod 0755 "$STAGE/sched" "$STAGE/daemon.sh" "$STAGE/service.sh" "$STAGE/customize.sh" "$STAGE/uninstall.sh"

rm -f "$OUT"
( cd "$STAGE" && zip -qr -9 "$OUT" . )

echo "已生成: $OUT"
unzip -l "$OUT" | tail -n +2 | head -30
