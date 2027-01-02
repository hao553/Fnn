#!/bin/sh
# 打包 Fnn 纯扩展 zip（不含 module.prop，不作为独立模块刷入）
#   - 扩展 zip 根目录直接是 ext.conf / ext.sh / lib/ / profiles/
#   - 安装方式：在核心 WebUI「扩展模块」卡片点「选择 zip 文件」从文件管理器选包
#     （或填入路径后点「添加扩展」），或 root 终端执行 sched ext install <zip>
#   - 不注册 Magisk 模块，模块列表始终只有 Fnn 核心一个
# 用法: sh tools/build-ext.sh <thread|mem|ext目录名>   →  dist/Fnn-ext-<id>-v<ver>.zip
set -e

ROOT=$(cd "$(dirname "$0")/.." && pwd)
ID=${1:-}
if [ -z "$ID" ]; then
  echo "用法: sh tools/build-ext.sh <thread|mem>" >&2
  exit 2
fi
SRC="$ROOT/ext/$ID"
if [ ! -f "$SRC/ext.conf" ]; then
  echo "未找到扩展: $SRC/ext.conf" >&2
  exit 1
fi
VER=$(sed -n 's/^EXT_VERSION=//p' "$SRC/ext.conf" | head -1 | tr -d ' \r\n')
[ -n "$VER" ] || { echo "ext.conf 缺少 EXT_VERSION" >&2; exit 1; }

OUT="$ROOT/dist/Fnn-ext-${ID}-v${VER}.zip"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$ROOT/dist" "$STAGE"
cp -R "$SRC"/. "$STAGE"/
# 扩展目录保持纯净：不带 module.prop，也不带任何独立模块外壳
rm -f "$STAGE/module.prop" "$STAGE/customize.sh" "$STAGE/post-fs-data.sh" \
      "$STAGE/service.sh" "$STAGE/uninstall.sh" "$STAGE/standalone.sh" 2>/dev/null || :
rm -rf "$STAGE/webroot" "$STAGE/standalone" "$STAGE/payload" 2>/dev/null || :
chmod 755 "$STAGE/ext.sh"
[ -d "$STAGE/lib" ] && chmod 644 "$STAGE/lib/"* 2>/dev/null || :
chmod 644 "$STAGE/ext.conf" 2>/dev/null || :
rm -f "$STAGE"/*.tmp "$STAGE"/*.bak 2>/dev/null || :

rm -f "$OUT"
( cd "$STAGE" && zip -qr -9 "$OUT" . )

echo "已生成: $OUT"
unzip -l "$OUT" | tail -n +2 | head -30
