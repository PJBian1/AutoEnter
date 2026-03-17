# AutoEnter ↩

**语音输入自动回车工具** — macOS 菜单栏应用

使用语音输入工具（如 Typeless、闪电说）在微信、飞书、VS Code 等应用中打字时，粘贴完成后自动按下回车键，省去手动确认的步骤。

## 为什么需要这个？

语音输入工具的工作方式是：识别语音 → 将文字通过 `Cmd+V` 粘贴到当前应用。但粘贴后你还需要手动按回车才能发送消息。

AutoEnter 监听语音输入工具发出的粘贴事件，在粘贴完成后自动按下回车键。

**工作流变化：**
```
之前：说话 → 语音识别 → 粘贴 → 手动按回车 → 发送
之后：说话 → 语音识别 → 粘贴 → 自动回车 → 发送  ✅
```

## 支持的应用

### 语音输入来源（可自定义）
- [Typeless](https://typeless.app) — macOS 语音输入工具
- 闪电说 (shandianshuo) — 另一款语音输入工具
- 任何通过 `Cmd+V` 粘贴文字的语音输入工具

### 目标应用（可自定义）
- 微信 (WeChat)
- 飞书 (Lark)
- VS Code / VS Code Insiders
- Tableau（或任何你需要的应用）

## 安装

### 前置条件
- macOS 13.0 (Ventura) 或更高版本
- Xcode Command Line Tools（`xcode-select --install`）

### 一键安装

```bash
git clone https://github.com/PJBian1/AutoEnter.git
cd AutoEnter
bash install.sh
```

安装脚本会自动：
1. 编译源码
2. 复制到 `/Applications`
3. 配置开机自启

### 手动编译

```bash
git clone https://github.com/PJBian1/AutoEnter.git
cd AutoEnter
bash build.sh
open AutoEnter.app
```

### 授权辅助功能权限

首次运行会弹出权限请求：

**系统设置** → **隐私与安全性** → **辅助功能** → 找到 **AutoEnter** → 打开开关

> ⚠️ 这是必需的权限。AutoEnter 需要监听键盘事件（检测粘贴操作）和模拟按键（发送回车），两者都需要辅助功能权限。

## 使用

安装完成后，菜单栏会出现 **↩** 图标。

### 菜单栏

| 操作 | 说明 |
|------|------|
| 点击 ↩ | 显示菜单 |
| 自动回车 | 切换开关（✓ = 开启） |
| 设置... | 打开设置窗口 |
| 退出 | 关闭程序 |

### 设置窗口

点击 **设置...** 可配置：

- **粘贴后延迟**：粘贴完成后等待多久再按回车（默认 100ms）
- **语音输入来源**：添加/删除语音输入工具的进程名
- **目标应用**：添加/删除需要自动回车的应用（使用 Bundle ID）

#### 如何查找应用的 Bundle ID

```bash
# 方法 1：使用 mdls
mdls -name kMDItemCFBundleIdentifier /Applications/微信.app

# 方法 2：使用 osascript
osascript -e 'id of app "WeChat"'
```

### 快捷键

| 快捷键 | 功能 |
|--------|------|
| `Ctrl+Shift+Enter` | 快速开关 AutoEnter |

### 配置文件

配置保存在 `~/.config/autoenter/config.plist`，也可以直接编辑：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>delay</key>
    <real>0.1</real>
    <key>source_processes</key>
    <array>
        <string>Typeless</string>
        <string>shandianshuo</string>
    </array>
    <key>target_apps</key>
    <array>
        <string>com.microsoft.VSCode</string>
        <string>com.tencent.xinWeChat</string>
        <string>com.electron.lark</string>
    </array>
</dict>
</plist>
```

## 工作原理

```
┌─────────────────────────────────────────┐
│  CGEventTap (监听全局键盘事件)           │
│                                         │
│  检测到 Cmd+V？                         │
│    ├── 来源是语音输入工具的进程？         │
│    │     ├── 当前窗口是目标应用？         │
│    │     │     └── ✅ 延迟后自动按 Enter  │
│    │     │                               │
│    │     └── ❌ 忽略                      │
│    └── ❌ 忽略                            │
└─────────────────────────────────────────┘
```

**关键设计：** AutoEnter 不是监听所有的 `Cmd+V`，而是只响应来自语音输入工具进程的粘贴事件。你自己手动 `Cmd+V` 粘贴时不会触发自动回车。

## 技术细节

- **语言**：Objective-C（单文件，~800 行）
- **框架**：Cocoa + CoreGraphics + Carbon
- **构建**：纯 `clang` 编译，不需要 Xcode
- **进程检测**：`proc_listpids` + `proc_name`，每 30 秒刷新
- **事件监听**：`CGEventTap`（需要辅助功能权限）
- **UI**：原生 AppKit，毛玻璃效果 + SF Symbols

## 卸载

```bash
bash uninstall.sh
```

或手动：
```bash
launchctl unload ~/Library/LaunchAgents/com.typeless.autoenter.plist
rm ~/Library/LaunchAgents/com.typeless.autoenter.plist
rm -rf /Applications/AutoEnter.app
rm -rf ~/.config/autoenter
```

## 文件结构

```
AutoEnter/
├── AutoEnter.m          # 全部源码（单文件）
├── build.sh             # 编译脚本
├── install.sh           # 一键安装
├── uninstall.sh         # 完全卸载
├── toggle.sh            # 命令行切换开关
├── com.typeless.autoenter.plist  # launchd 模板
├── LICENSE              # MIT License
└── README.md
```

## 许可证

[MIT License](LICENSE)

## 作者

边淬火 ([@PJBian1](https://github.com/PJBian1))
