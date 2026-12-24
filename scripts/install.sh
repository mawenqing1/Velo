#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/Velo.app"
DEST="/Applications/Velo.app"

if [ ! -d "$APP" ]; then
    "$ROOT/scripts/build_app.sh"
fi

rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "已安装到 $DEST"
open "$DEST"
