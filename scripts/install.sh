#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/Velo.app"
DEST="/Applications/Velo.app"

if [ ! -d "$APP" ]; then
    "$ROOT/scripts/build_app.sh"
fi

if pgrep -x Velo >/dev/null 2>&1; then
    echo "检测到运行中的 Velo，正在退出..."
    osascript -e 'tell application "Velo" to quit' >/dev/null 2>&1 || true
    sleep 0.5
    pkill -x Velo 2>/dev/null || true
fi

rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "已安装到 $DEST"
open "$DEST"
