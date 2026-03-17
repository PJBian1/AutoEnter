#!/bin/bash

echo "==> 停止 AutoEnter..."
launchctl unload ~/Library/LaunchAgents/com.typeless.autoenter.plist 2>/dev/null || true
pkill -f "AutoEnter" 2>/dev/null || true

echo "==> 删除文件..."
rm -f ~/Library/LaunchAgents/com.typeless.autoenter.plist
rm -rf /Applications/AutoEnter.app
rm -rf ~/.config/autoenter
rm -f /tmp/autoenter.pid /tmp/autoenter.log

echo ""
echo "✅ AutoEnter 已完全卸载。"
