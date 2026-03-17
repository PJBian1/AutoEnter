#!/bin/bash
set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

echo "==> 编译 AutoEnter..."
bash build.sh

echo ""
echo "==> 安装到 /Applications..."
cp -R "$DIR/AutoEnter.app" /Applications/AutoEnter.app

echo "==> 配置开机自启..."
PLIST="$HOME/Library/LaunchAgents/com.typeless.autoenter.plist"

# 停止旧服务
launchctl unload "$PLIST" 2>/dev/null || true
pkill -f "AutoEnter" 2>/dev/null || true
sleep 0.5

# 写入 plist，路径指向 /Applications
cat > "$PLIST" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.typeless.autoenter</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/AutoEnter.app/Contents/MacOS/AutoEnter</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/tmp/autoenter.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/autoenter.log</string>
</dict>
</plist>
EOF

launchctl load "$PLIST"

echo ""
echo "✅ 安装完成！"
echo ""
echo "⚠️  首次运行需要授权辅助功能权限："
echo "   系统设置 → 隐私与安全性 → 辅助功能 → 找到 AutoEnter → 打开开关"
echo ""
echo "菜单栏会出现 ↩ 图标，点击即可使用。"
