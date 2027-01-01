#!/bin/sh
# Renders the views of the keyboard into src/assets/render. Needs a Mac with Blender, Chrome and Bun.
# Usage: render.sh [scale] [samples] [views...]
set -e
cd "$(dirname "$0")"
scale="${1:-1}" samples="${2:-256}"
[ $# -gt 2 ] && shift 2 || set --
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

bun layout.ts "$work"
# Without the GPU: with it, Chrome sometimes saves a picture this large before every part of it is drawn.
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --allow-file-access-from-files --hide-scrollbars \
  --force-device-scale-factor=2 --window-size=8192,3390 --disable-gpu --screenshot="$work/legends.png" "file://$work/legends.html" 2>/dev/null
blender -b --python-exit-code 1 -P keyboard.py -- "$work" "$scale" "$samples" "$@"
bun encode.ts "$work"
