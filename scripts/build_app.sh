#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "[1/4] 编译 Release 版本..."
CACHE_DIR="${VELO_CACHE_DIR:-/tmp/velo-clang}"
SPM_CACHE="${VELO_SPM_CACHE:-/tmp/velo-spm}"
mkdir -p "$CACHE_DIR" "$SPM_CACHE"
CLANG_MODULE_CACHE_PATH="$CACHE_DIR" SWIFT_MODULECACHE_PATH="$CACHE_DIR" \
swift build -c release --disable-sandbox --cache-path "$SPM_CACHE" -Xswiftc -module-cache-path -Xswiftc "$CACHE_DIR"

BIN="$ROOT/.build/release/Velo"
APP="$ROOT/Velo.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "[2/4] 组装 Velo.app 目录结构..."
rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"
cp "$BIN" "$MACOS/Velo"
chmod +x "$MACOS/Velo"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>Velo</string>
    <key>CFBundleExecutable</key>
    <string>Velo</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.velo.launcher</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Velo</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Velo 需要控制 System Events 与 Finder 来执行锁屏、睡眠、清空废纸篓、切换深色模式等系统命令。</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "[3/4] 生成 AppIcon.icns..."
CLANG_MODULE_CACHE_PATH="$CACHE_DIR" SWIFT_MODULECACHE_PATH="$CACHE_DIR" swift "$ROOT/scripts/make_icon.swift" "$RESOURCES/AppIcon.icns"

echo "[4/4] 执行 Ad-hoc 签名（固定 designated requirement）..."
codesign --force --deep --sign - --requirements '=designated => identifier "com.velo.launcher"' "$APP"

echo "打包完成：$APP"
