import AppKit
import Darwin
import Foundation

/// 快捷操作数据模型与执行引擎（支持内置系统操作、Shell、AppleScript、打开网址与打开应用）。
struct QuickActionItem: Codable, Equatable, Identifiable {
    enum ActionType: String, Codable, CaseIterable {
        case builtin
        case shell
        case appleScript
        case openURL
        case openApp

        var displayName: String {
            switch self {
            case .builtin: return "内置系统操作"
            case .shell: return "Shell 命令"
            case .appleScript: return "AppleScript"
            case .openURL: return "打开网址"
            case .openApp: return "打开应用"
            }
        }
    }

    enum BuiltinAction: String, Codable, CaseIterable {
        case screenshotArea
        case screenshotFile
        case lockScreen
        case toggleMute
        case toggleDarkMode
        case sleepDisplay
        case openSettings

        var displayName: String {
            switch self {
            case .screenshotArea: return "区域截图到剪贴板"
            case .screenshotFile: return "区域截图存桌面"
            case .lockScreen: return "立即锁屏"
            case .toggleMute: return "静音 / 取消静音"
            case .toggleDarkMode: return "切换深色/浅色模式"
            case .sleepDisplay: return "关闭显示器"
            case .openSettings: return "打开 DockBar 设置"
            }
        }

        var defaultTitle: String {
            switch self {
            case .screenshotArea: return "截图"
            case .screenshotFile: return "存图"
            case .lockScreen: return "锁屏"
            case .toggleMute: return "静音"
            case .toggleDarkMode: return "外观"
            case .sleepDisplay: return "息屏"
            case .openSettings: return "设置"
            }
        }

        var defaultSymbol: String {
            switch self {
            case .screenshotArea: return "camera.viewfinder"
            case .screenshotFile: return "photo.badge.plus"
            case .lockScreen: return "lock.fill"
            case .toggleMute: return "speaker.slash.fill"
            case .toggleDarkMode: return "circle.lefthalf.filled"
            case .sleepDisplay: return "moon.zzz.fill"
            case .openSettings: return "gearshape.fill"
            }
        }
    }

    var id: String
    var title: String
    var symbolName: String
    var type: ActionType
    /// payload 含义随 type 变化：
    /// - builtin: BuiltinAction.rawValue
    /// - shell: zsh 脚本字符串
    /// - appleScript: AppleScript 脚本
    /// - openURL: URL 字符串（如 https://github.com）
    /// - openApp: App 路径（/Applications/Safari.app）或 Bundle ID
    var payload: String

    init(
        id: String = UUID().uuidString,
        title: String,
        symbolName: String,
        type: ActionType,
        payload: String
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.type = type
        self.payload = payload
    }

    static var defaultActions: [QuickActionItem] {
        [
            QuickActionItem(
                id: "builtin-screenshot",
                title: "截图",
                symbolName: BuiltinAction.screenshotArea.defaultSymbol,
                type: .builtin,
                payload: BuiltinAction.screenshotArea.rawValue
            ),
            QuickActionItem(
                id: "builtin-lock",
                title: "锁屏",
                symbolName: BuiltinAction.lockScreen.defaultSymbol,
                type: .builtin,
                payload: BuiltinAction.lockScreen.rawValue
            ),
            QuickActionItem(
                id: "builtin-mute",
                title: "静音",
                symbolName: BuiltinAction.toggleMute.defaultSymbol,
                type: .builtin,
                payload: BuiltinAction.toggleMute.rawValue
            ),
            QuickActionItem(
                id: "builtin-darkmode",
                title: "外观",
                symbolName: BuiltinAction.toggleDarkMode.defaultSymbol,
                type: .builtin,
                payload: BuiltinAction.toggleDarkMode.rawValue
            )
        ]
    }

    var subtitle: String {
        switch type {
        case .builtin:
            return BuiltinAction(rawValue: payload)?.displayName ?? payload
        case .shell:
            return "Shell: \(payload)"
        case .appleScript:
            return "AppleScript"
        case .openURL:
            return payload
        case .openApp:
            return payload
        }
    }
}

enum QuickActionRunner {
    private typealias LockScreenFn = @convention(c) () -> Void

    static func run(_ item: QuickActionItem) {
        DebugLog.write("quickAction.run title=\(item.title) type=\(item.type.rawValue)")
        switch item.type {
        case .builtin:
            guard let builtin = QuickActionItem.BuiltinAction(rawValue: item.payload) else { return }
            runBuiltin(builtin)
        case .shell:
            runShell(item.payload)
        case .appleScript:
            runAppleScript(item.payload)
        case .openURL:
            openURL(item.payload)
        case .openApp:
            openApp(item.payload)
        }
    }

    private static func runBuiltin(_ action: QuickActionItem.BuiltinAction) {
        switch action {
        case .screenshotArea:
            spawn("/usr/sbin/screencapture", arguments: ["-i", "-c"])
        case .screenshotFile:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            let path = desktop.appendingPathComponent("Screenshot-\(formatter.string(from: Date())).png").path
            spawn("/usr/sbin/screencapture", arguments: ["-i", path])
        case .lockScreen:
            lockScreenImmediately()
        case .toggleMute:
            runAppleScript("""
            set curMuted to output muted of (get volume settings)
            set volume output muted (not curMuted)
            """)
        case .toggleDarkMode:
            runAppleScript("""
            tell application "System Events"
                tell appearance preferences
                    set dark mode to not dark mode
                end tell
            end tell
            """)
        case .sleepDisplay:
            spawn("/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .openSettings:
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.yanghuanrong.dockbar.debug.show-settings"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    private static func lockScreenImmediately() {
        // 优先使用系统私有 login.framework 的 SACLockScreenImmediate（零延迟真锁屏，与 ⌃⌘Q 相同）
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: LockScreenFn.self)
            fn()
            return
        }
        // 回退：发送 Control+Command+Q
        runAppleScript("""
        tell application "System Events" to keystroke "q" using {control down, command down}
        """)
    }

    private static func runShell(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        spawn("/bin/zsh", arguments: ["-lc", trimmed])
    }

    private static func runAppleScript(_ source: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", trimmed]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }
    }

    private static func openURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized) else { return }
        NSWorkspace.shared.open(url)
    }

    private static func openApp(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("/") {
            let url = URL(fileURLWithPath: trimmed)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
            return
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
            return
        }
        spawn("/usr/bin/open", arguments: ["-a", trimmed])
    }

    private static func spawn(_ path: String, arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = arguments
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }
    }
}
