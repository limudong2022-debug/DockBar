<div align="center">

<img src="Resources/AppIcon-1024.png" width="160" alt="DockBar"/>

# DockBar（个性化升级版）

> 在 MacBook Pro Touch Bar 上打造高颜值 Dock + 实用小部件工作台，同时保留右侧系统控制条

原生 Swift · **同时支持 Intel（x86_64）与 Apple Silicon（arm64）Universal** · macOS 13+ · 点击菜单栏图标打开设置

</div>

---

## 核心功能

- **Touch Bar Dock**：固定应用、正在运行的应用、废纸篓与红点角标；点击切换并置顶/恢复最小化窗口；长按呼出二级操作条（切换窗口 / 隐藏 / 退出 / 调整顺序）
- **时钟与日期组件**：等宽数字时间 + 日期星期；支持 24 小时制/秒数开关；**短按**切换显示模式（常规 / 带秒数 / 完整日期），**长按**打开系统日历
- **系统监控组件**：零子进程原生采集（Mach / `getifaddrs` / IOKit），实时显示 **CPU / 内存 / 实时网速 / 电池电量与充电状态**；**短按**轮换详情视图，**长按**打开活动监视器
- **音乐播放组件（交互 & Intel 全面升级）**：
  - 保留彩虹光墙进度与封面跑马灯，融入统一主题键帽风格
  - **短按**播放/暂停 · **左滑**下一首 · **右滑**上一首 · **长按**跳回当前播放器 App
  - 可选开启右侧紧凑 **⏮ / ⏭** 切歌按钮
  - **Intel MacBook Pro（macOS 15 Sequoia）全通道兼容**：自动检测架构切片，支持 Universal `mediaremote-adapter`、进程内直连 `MediaRemote.framework` 及 Apple Music / Spotify AppleScript 回退
- **自定义快捷操作栏**：
  - 内置一键区域截图（剪贴板/存桌面）、立即锁屏、静音切换、深浅色模式切换、息屏等
  - 可在设置页自由增删改排序，绑定 **Shell 命令 / AppleScript / 打开网址 / 打开应用**，可选纯图标或图标+文字模式
- **可视化自由布局与统一主题**：
  - 提供 **深空灰 / 午夜蓝 / 纯黑极简 / 极光紫** 4 套统一圆角键帽主题
  - 设置页「布局与外观」画布支持**拖动任意组件边缘实时调宽**、**拖动色块调整顺序或跨过 Dock 切换左/右侧**
- **精简轻量**：已移除 Magpie 额度模块，保留右侧原生系统控制条（可选隐藏）

## 从源码构建（Intel / Apple Silicon / Universal）

需要 macOS 13+ 与 Xcode Command Line Tools：

```bash
# 1. （推荐，Intel Mac 运行 macOS 15.4+ 识别浏览器/全播放器音乐必需）
#    先编译 Universal (arm64 + x86_64) 音乐适配库，需要 cmake（brew install cmake）
./scripts/build-mediaremote-adapter.sh

# 2. 编译当前本机架构（Intel Mac 自动编 x86_64，M 芯片自动编 arm64）
./scripts/build.sh
open build/DockBar.app

# 或打 Universal（Intel + Apple Silicon 双架构通用）DMG：
./scripts/build.sh dmg --universal
```

### GitHub Actions 云端一键打包 Universal DMG

在自己的 GitHub Fork 仓库中打开 **Actions → Build & Release Universal DMG → Run workflow**，会自动在 macOS 15 Runner 上编译 Universal `MediaRemoteAdapter.framework` 并打包 `DockBar-x.y.z-universal.dmg`，直接下载安装即可。

### 首次打开

未公证时若系统提示无法验证开发者，右键 `DockBar.app` → 打开，或执行：

```bash
sudo xattr -d com.apple.quarantine /Applications/DockBar.app
```

然后到「系统设置 → 隐私与安全性 → 辅助功能」勾选 DockBar；「系统设置 → 键盘 → 触控栏显示」请选择「App 控制」或「展开的控制条」。
