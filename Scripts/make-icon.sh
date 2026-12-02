#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

master="BrandAssets/sources/logo/gojo-brushed-silver.png"
platform="BrandAssets/platform/macos"
colors="BrandAssets/exports/logo/color"
web="BrandAssets/exports/web"
desktop="desktop/src-tauri/icons"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
iconset="$tmp/Gojo.iconset"
mkdir -p "$iconset"

# 用同一张定稿生成各平台尺寸，保留原图中的拉丝纹理与透明边缘。
for size in 16 32 48 64 128 180 192 256 512 1024; do
  sips --resampleWidth "$size" "$master" --out "$tmp/$size.png" >/dev/null
done

for points in 16 32 128 256 512; do
  cp "$tmp/$points.png" "$iconset/icon_${points}x${points}.png"
  cp "$tmp/$((points * 2)).png" "$iconset/icon_${points}x${points}@2x.png"
done
iconutil -c icns "$iconset" -o "$tmp/Gojo.icns"

# ICO supports a PNG for each size. A zero dimension in its directory means 256.
python3 - "$tmp" <<'PY'
from pathlib import Path
import struct
import sys

folder = Path(sys.argv[1])
sizes = (16, 32, 48, 64, 256)
images = [(folder / f"{s}.png").read_bytes() for s in sizes]
directory = bytearray(struct.pack("<HHH", 0, 1, len(sizes)))
offset = 6 + 16 * len(sizes)
for size, image in zip(sizes, images):
    dimension = size % 256
    directory.extend(struct.pack("<BBBBHHII", dimension, dimension, 0, 0, 1, 32, len(image), offset))
    offset += len(image)
(folder / "Gojo.ico").write_bytes(directory + b"".join(images))
PY

mkdir -p "$platform/Gojo.iconset" "$colors" "$web" "$desktop"
cp "$iconset"/*.png "$platform/Gojo.iconset/"
cp "$tmp/Gojo.icns" "$platform/Gojo.icns"
cp "$tmp/Gojo.icns" Sources/Gojo/Resources/Gojo.icns
cp "$tmp/Gojo.ico" "$desktop/icon.ico"
cp "$tmp/128.png" "$desktop/icon.png"
for size in 16 32 64 128 256 512 1024; do
  cp "$tmp/$size.png" "$colors/gojo-logo-$size.png"
done
cp "$tmp/Gojo.ico" "$web/favicon.ico"
cp "$tmp/180.png" "$web/apple-touch-icon.png"
cp "$tmp/192.png" "$web/icon-192.png"
cp "$tmp/512.png" "$web/icon-512.png"
echo "Gojo 折角 G 图标已生成。"
