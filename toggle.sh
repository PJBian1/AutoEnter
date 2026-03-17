#!/bin/bash
# 通过 SIGUSR1 信号切换 AutoEnter 开关
PID_FILE="/tmp/typeless-vscode-autoenter.pid"

if [ ! -f "$PID_FILE" ]; then
    echo "typeless-vscode-autoenter 未运行"
    exit 1
fi

PID=$(cat "$PID_FILE")
if kill -0 "$PID" 2>/dev/null; then
    kill -SIGUSR1 "$PID"
    echo "已切换 AutoEnter 状态"
else
    echo "进程 $PID 不存在，清理 PID 文件"
    rm -f "$PID_FILE"
    exit 1
fi
