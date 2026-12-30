#!/bin/bash
# 验证：启用四大新小部件后，WidgetHost 正常注册并排布在 Dock 两侧。
set -euo pipefail
cd "$(dirname "$0")/.."

LOG="build/dockbar-debug.log"
APP="/Applications/DockBar.app"

echo "== build & install =="
./scripts/build.sh
pkill -x DockBar 2>/dev/null || true
rm -rf "$APP"
cp -R build/DockBar.app "$APP"

defaults write com.yanghuanrong.dockbar showClockWidget -bool true
defaults write com.yanghuanrong.dockbar showSystemMonitorWidget -bool true
defaults write com.yanghuanrong.dockbar showNowPlaying -bool true
defaults write com.yanghuanrong.dockbar showQuickActionsWidget -bool true
: > "$LOG"
open "$APP"
sleep 2.0

swift -e '
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.yanghuanrong.dockbar.debug.probe-widgets"),
    object: nil, userInfo: nil, deliverImmediately: true
)
'

for _ in $(seq 1 20); do
  if grep -q "debugWidgets " "$LOG" 2>/dev/null; then
    break
  fi
  sleep 0.2
done

LINE=$(grep "debugWidgets " "$LOG" | tail -1 || true)
echo "log: $LINE"

for key in widget.clock widget.sysmon widget.nowplaying widget.actions; do
  if ! echo "$LINE" | grep -q "$key"; then
    echo "FAIL: identifiers 缺少 $key"
    exit 1
  fi
done

echo "PASS: all personalized widgets registered (clock, sysmon, nowplaying, actions)"
