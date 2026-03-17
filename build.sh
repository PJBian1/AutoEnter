#!/bin/bash
set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

APP="$DIR/AutoEnter.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
BIN="$MACOS/AutoEnter"

echo "==> 创建 App Bundle 结构..."
mkdir -p "$MACOS"

# Info.plist
cat > "$CONTENTS/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.typeless.autoenter</string>
    <key>CFBundleName</key>
    <string>AutoEnter</string>
    <key>CFBundleDisplayName</key>
    <string>AutoEnter</string>
    <key>CFBundleExecutable</key>
    <string>AutoEnter</string>
    <key>CFBundleVersion</key>
    <string>1.0.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> 编译 AutoEnter..."
clang -fobjc-arc AutoEnter.m \
    -framework Cocoa \
    -framework CoreGraphics \
    -framework Carbon \
    -O2 -Wall -Wextra \
    -o "$BIN"

# 用固定 bundle identifier 签名，保持辅助功能权限不失效
codesign -f -s - --identifier "com.typeless.autoenter" "$APP"

echo ""
echo "✅ 编译完成: $APP"
echo ""
echo "运行方式："
echo "  open $APP"
echo ""
echo "开机自启（可选）："
echo "  cp com.typeless.autoenter.plist ~/Library/LaunchAgents/"
echo "  launchctl load ~/Library/LaunchAgents/com.typeless.autoenter.plist"
