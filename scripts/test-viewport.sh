#!/bin/bash
# 验证：Dock 视口随「总宽 − 所有启用小部件 − 安全余量」自动适配，不溢出黑屏。
set -euo pipefail
cd "$(dirname "$0")/.."

LOG="build/dockbar-debug.log"
APP="/Applications/DockBar.app"

echo "== build & install =="
./scripts/build.sh
pkill -x DockBar 2>/dev/null || true
rm -rf "$APP"
cp -R build/DockBar.app "$APP"

defaults write com.yanghuanrong.dockbar showControlStrip -bool true
defaults write com.yanghuanrong.dockbar showClockWidget -bool true
defaults write com.yanghuanrong.dockbar showSystemMonitorWidget -bool true
defaults write com.yanghuanrong.dockbar showNowPlaying -bool true
defaults write com.yanghuanrong.dockbar showQuickActionsWidget -bool true
defaults write com.yanghuanrong.dockbar dockIconSpacing -int 2
: > "$LOG"
open "$APP"
sleep 2.5

if ! pgrep -x DockBar >/dev/null; then
  echo "FAIL: DockBar 未启动"
  exit 1
fi

for _ in $(seq 1 30); do
  if grep -qE "viewport spacing=.*dock=[0-9]+" "$LOG" 2>/dev/null; then
    break
  fi
  sleep 0.2
done

LINE=$(grep -E "viewport spacing=.*dock=[0-9]+" "$LOG" | tail -1 || true)
echo "log: $LINE"

if [[ -z "$LINE" ]]; then
  echo "FAIL: 没有 viewport 日志"
  exit 1
fi

VIEW=$(echo "$LINE" | grep -oE 'view=[0-9]+' | head -1 | cut -d= -f2)
DOCK=$(echo "$LINE" | grep -oE 'dock=[0-9]+' | head -1 | cut -d= -f2)
WIDGETS=$(echo "$LINE" | grep -oE 'widgets=[0-9]+' | head -1 | cut -d= -f2)

if [[ "${VIEW:-0}" -lt 160 ]]; then
  echo "FAIL: viewport too narrow view=${VIEW:-0}"
  exit 1
fi

if [[ "${VIEW:-0}" -ne "${DOCK:-0}" ]]; then
  echo "FAIL: view(${VIEW:-0}) != dock(${DOCK:-0})"
  exit 1
fi

echo "PASS: viewport view=$VIEW dock=$DOCK widgets=$WIDGETS"
exit 0
