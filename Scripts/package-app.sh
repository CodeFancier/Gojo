#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP="$PROJECT_DIR/build/Gojo.app"
SCRATCH_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gojo-package.XXXXXX")"

cleanup() {
  rm -rf "$SCRATCH_DIR"
}
trap cleanup EXIT

cd "$PROJECT_DIR"

# 使用一次性 SwiftPM 构建目录，避免 .build 中的历史增量产物进入安装包。
swift build -c release --scratch-path "$SCRATCH_DIR"
BINDIR="$(swift build -c release --scratch-path "$SCRATCH_DIR" --show-bin-path)"
BIN="$BINDIR/Gojo"

if [[ ! -x "$BIN" ]]; then
  echo "未找到新编译的 Gojo 可执行文件：$BIN" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Gojo"
cp Sources/Gojo/Resources/Info.plist "$APP/Contents/Info.plist"

# 字标等图片资源放入标准位置 Contents/Resources/，由 Bundle.main 加载；codesign 可干净处理。
cp Sources/Gojo/Resources/gojo-wordmark.png "$APP/Contents/Resources/gojo-wordmark.png"

# 应用图标：若缺失则从 SVG 生成
if [ ! -f Sources/Gojo/Resources/Gojo.icns ]; then
  ./Scripts/make-icon.sh
fi
cp Sources/Gojo/Resources/Gojo.icns "$APP/Contents/Resources/Gojo.icns"

# 本地自签名，便于首次右键"打开"运行
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "已生成 $APP"

