#!/bin/bash
# Renders Support/AppIcon.svg to Support/AppIcon.icns. Only needed after changing the SVG.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
{ echo '<!doctype html><style>*{margin:0}svg{display:block}</style>'; cat Support/AppIcon.svg; } > "$work/icon.html"
"$chrome" --headless=new --user-data-dir="$work/profile" --default-background-color=00000000 --hide-scrollbars \
  --window-size=1024,1024 --screenshot="$work/1024.png" "file://$work/icon.html" >/dev/null 2>&1
mkdir "$work/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$work/1024.png" --out "$work/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$work/1024.png" --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o Support/AppIcon.icns
