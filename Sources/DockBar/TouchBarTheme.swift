import AppKit

/// Touch Bar 统一视觉主题：所有小部件键帽、高光与强调色保持同一设计语言。
enum TouchBarTheme: String, CaseIterable {
    case graphite
    case midnight
    case obsidian
    case aurora

    var displayName: String {
        switch self {
        case .graphite: return "深空灰"
        case .midnight: return "午夜蓝"
        case .obsidian: return "纯黑极简"
        case .aurora: return "极光紫"
        }
    }

    var keycapCornerRadius: CGFloat { 7 }

    /// 通用小部件键帽底色
    var keycapBackground: NSColor {
        switch self {
        case .graphite:
            return NSColor(white: 1.0, alpha: 0.13)
        case .midnight:
            return NSColor(hue: 0.59, saturation: 0.52, brightness: 0.17, alpha: 1.0)
        case .obsidian:
            return NSColor(white: 1.0, alpha: 0.08)
        case .aurora:
            return NSColor(hue: 0.74, saturation: 0.42, brightness: 0.17, alpha: 1.0)
        }
    }

    /// 键帽细描边（让深色键帽在 OLED Touch Bar 上边界更利落）
    var keycapBorder: NSColor {
        switch self {
        case .graphite:
            return NSColor(white: 1.0, alpha: 0.08)
        case .midnight:
            return NSColor(hue: 0.58, saturation: 0.55, brightness: 0.65, alpha: 0.22)
        case .obsidian:
            return NSColor(white: 1.0, alpha: 0.12)
        case .aurora:
            return NSColor(hue: 0.76, saturation: 0.50, brightness: 0.75, alpha: 0.22)
        }
    }

    /// 音乐组件光墙底色（比普通键帽略深以突出光柱层次）
    var musicBackground: NSColor {
        switch self {
        case .graphite:
            return NSColor(hue: 0.58, saturation: 0.35, brightness: 0.12, alpha: 1.0)
        case .midnight:
            return NSColor(hue: 0.57, saturation: 0.68, brightness: 0.13, alpha: 1.0)
        case .obsidian:
            return NSColor(white: 0.07, alpha: 1.0)
        case .aurora:
            return NSColor(hue: 0.75, saturation: 0.60, brightness: 0.13, alpha: 1.0)
        }
    }

    /// 主强调色（进度条、快捷按钮高亮、时钟点缀等）
    var accentColor: NSColor {
        switch self {
        case .graphite:
            return NSColor(calibratedRed: 0.35, green: 0.68, blue: 1.0, alpha: 1.0)
        case .midnight:
            return NSColor(calibratedRed: 0.25, green: 0.80, blue: 0.98, alpha: 1.0)
        case .obsidian:
            return NSColor(calibratedRed: 0.24, green: 0.86, blue: 0.64, alpha: 1.0)
        case .aurora:
            return NSColor(calibratedRed: 0.76, green: 0.52, blue: 1.0, alpha: 1.0)
        }
    }

    /// Dock 前台活跃应用背景色
    var activeDockTileBackground: NSColor {
        switch self {
        case .graphite:
            return NSColor(white: 1.0, alpha: 0.22)
        case .midnight:
            return NSColor(hue: 0.58, saturation: 0.50, brightness: 0.42, alpha: 0.65)
        case .obsidian:
            return NSColor(white: 1.0, alpha: 0.15)
        case .aurora:
            return NSColor(hue: 0.75, saturation: 0.48, brightness: 0.44, alpha: 0.65)
        }
    }

    /// 键帽按压高亮色
    var highlightBackground: NSColor {
        accentColor.withAlphaComponent(0.32)
    }

    /// 统一给键帽容器套用圆角、底色与细描边
    func applyKeycapStyle(to view: NSView, isMusic: Bool = false) {
        view.wantsLayer = true
        view.layer?.cornerRadius = keycapCornerRadius
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = (isMusic ? musicBackground : keycapBackground).cgColor
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = keycapBorder.cgColor
    }
}
