import Foundation

enum SettingsKey {
    static let enabled = "enabled"
    static let showPinned = "showPinned"
    static let hideFinder = "hideFinder"
    static let showTrash = "showTrash"
    static let showControlStrip = "showControlStrip"
    static let dockIconSpacing = "dockIconSpacing"
    static let touchBarTheme = "touchBarTheme"

    // 开关
    static let showClockWidget = "showClockWidget"
    static let showSystemMonitorWidget = "showSystemMonitorWidget"
    static let showNowPlaying = "showNowPlaying"
    static let showQuickActionsWidget = "showQuickActionsWidget"

    // 宽度
    static let clockWidgetWidth = "clockWidgetWidth"
    static let systemMonitorWidgetWidth = "systemMonitorWidgetWidth"
    static let nowPlayingWidgetWidth = "nowPlayingWidgetWidth"
    static let quickActionsWidgetWidth = "quickActionsWidgetWidth"

    // 时钟配置
    static let clockUse24Hour = "clockUse24Hour"
    static let clockShowSeconds = "clockShowSeconds"
    static let clockShowDate = "clockShowDate"

    // 系统监控配置
    static let sysmonShowCPU = "sysmonShowCPU"
    static let sysmonShowMemory = "sysmonShowMemory"
    static let sysmonShowNetwork = "sysmonShowNetwork"
    static let sysmonShowBattery = "sysmonShowBattery"

    // 音乐组件配置
    static let nowPlayingShowTrackButtons = "nowPlayingShowTrackButtons"

    // 快捷操作
    static let quickActionsJSON = "quickActionsJSON"
    static let quickActionsShowLabels = "quickActionsShowLabels"

    // 排序与左右侧
    static let widgetOrderKeys = "widgetOrderKeys"
    static let widgetSides = "widgetSides"
}

enum Settings {
    private static let defaults = UserDefaults.standard

    /// 图标槽固定 40pt，只调间距
    static let dockTileWidth = 40
    static let dockIconPointSize: CGFloat = 24
    static let dockIconSpacingRange = 0 ... 12

    static let clockWidgetWidthRange = 64 ... 160
    static let systemMonitorWidgetWidthRange = 76 ... 240
    static let nowPlayingWidgetWidthRange = 110 ... 300
    static let quickActionsWidgetWidthRange = 56 ... 280

    static let clockWidgetDefaultWidth = 86
    static let systemMonitorWidgetDefaultWidth = 118
    static let nowPlayingWidgetDefaultWidth = 144
    static let quickActionsWidgetDefaultWidth = 114

    /// Dock 吃满剩余宽度时的下限，避免被组件挤没
    static let dockMinWidth = 160

    /// 所有支持注册的内置 widget key（默认顺序）
    static let allWidgetKeys = ["clock", "sysmon", "nowplaying", "actions"]

    /// present 后实测的 App 区总宽；有值时优先于经验常量。
    private static var measuredContentWidth: Int?

    static func registerDefaults() {
        defaults.register(defaults: [
            SettingsKey.enabled: true,
            SettingsKey.showPinned: true,
            SettingsKey.hideFinder: true,
            SettingsKey.showTrash: true,
            SettingsKey.showControlStrip: true,
            SettingsKey.touchBarTheme: TouchBarTheme.graphite.rawValue,

            SettingsKey.showClockWidget: true,
            SettingsKey.showSystemMonitorWidget: true,
            SettingsKey.showNowPlaying: true,
            SettingsKey.showQuickActionsWidget: true,

            SettingsKey.clockWidgetWidth: clockWidgetDefaultWidth,
            SettingsKey.systemMonitorWidgetWidth: systemMonitorWidgetDefaultWidth,
            SettingsKey.nowPlayingWidgetWidth: nowPlayingWidgetDefaultWidth,
            SettingsKey.quickActionsWidgetWidth: quickActionsWidgetDefaultWidth,

            SettingsKey.clockUse24Hour: true,
            SettingsKey.clockShowSeconds: false,
            SettingsKey.clockShowDate: true,

            SettingsKey.sysmonShowCPU: true,
            SettingsKey.sysmonShowMemory: true,
            SettingsKey.sysmonShowNetwork: false,
            SettingsKey.sysmonShowBattery: true,

            SettingsKey.nowPlayingShowTrackButtons: false,
            SettingsKey.quickActionsShowLabels: false
        ])
        migrateFromLegacyDefaultsIfNeeded()
        // 撤销此前为排黑屏而强制关掉控制条的一次性标记，恢复默认显示
        if defaults.bool(forKey: "didResetControlStripForVisibility") {
            defaults.set(true, forKey: SettingsKey.showControlStrip)
            defaults.removeObject(forKey: "didResetControlStripForVisibility")
        }
        // 首次安装默认把快捷操作放到 Dock 右侧（系统控制条前），信息类放左侧
        if defaults.dictionary(forKey: SettingsKey.widgetSides) == nil {
            defaults.set([
                "clock": "left",
                "sysmon": "left",
                "nowplaying": "left",
                "actions": "right"
            ], forKey: SettingsKey.widgetSides)
        }
    }

    private static func migrateFromLegacyDefaultsIfNeeded() {
        let flag = "didMigrateFromTouchBarApp"
        guard !defaults.bool(forKey: flag) else { return }
        defer { defaults.set(true, forKey: flag) }
        guard let legacy = defaults.persistentDomain(forName: "com.yanghuanrong.touchbar"), !legacy.isEmpty else {
            return
        }
        for (key, value) in legacy where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        DebugLog.write("Settings.migratedFromTouchBar keys=\(legacy.count)")
    }

    // MARK: - 通用 Dock 设置

    static var enabled: Bool {
        get { defaults.bool(forKey: SettingsKey.enabled) }
        set { defaults.set(newValue, forKey: SettingsKey.enabled) }
    }

    /// true = 显示 Dock 固定 App；false = 只显示正在运行的 App
    static var showPinned: Bool {
        get { defaults.bool(forKey: SettingsKey.showPinned) }
        set { defaults.set(newValue, forKey: SettingsKey.showPinned) }
    }

    static var hideFinder: Bool {
        get { defaults.bool(forKey: SettingsKey.hideFinder) }
        set { defaults.set(newValue, forKey: SettingsKey.hideFinder) }
    }

    static var showTrash: Bool {
        get { defaults.bool(forKey: SettingsKey.showTrash) }
        set { defaults.set(newValue, forKey: SettingsKey.showTrash) }
    }

    /// true = 右侧保留系统 Control Strip（音量等）；false = 占满整条
    static var showControlStrip: Bool {
        get { defaults.bool(forKey: SettingsKey.showControlStrip) }
        set { defaults.set(newValue, forKey: SettingsKey.showControlStrip) }
    }

    /// 统一键帽主题
    static var touchBarTheme: TouchBarTheme {
        get {
            guard let raw = defaults.string(forKey: SettingsKey.touchBarTheme),
                  let theme = TouchBarTheme(rawValue: raw)
            else { return .graphite }
            return theme
        }
        set {
            defaults.set(newValue.rawValue, forKey: SettingsKey.touchBarTheme)
        }
    }

    // MARK: - 组件开关

    static var showClockWidget: Bool {
        get { defaults.bool(forKey: SettingsKey.showClockWidget) }
        set { defaults.set(newValue, forKey: SettingsKey.showClockWidget) }
    }

    static var showSystemMonitorWidget: Bool {
        get { defaults.bool(forKey: SettingsKey.showSystemMonitorWidget) }
        set { defaults.set(newValue, forKey: SettingsKey.showSystemMonitorWidget) }
    }

    static var showNowPlaying: Bool {
        get { defaults.bool(forKey: SettingsKey.showNowPlaying) }
        set { defaults.set(newValue, forKey: SettingsKey.showNowPlaying) }
    }

    static var showQuickActionsWidget: Bool {
        get { defaults.bool(forKey: SettingsKey.showQuickActionsWidget) }
        set { defaults.set(newValue, forKey: SettingsKey.showQuickActionsWidget) }
    }

    static func isWidgetEnabled(_ key: String) -> Bool {
        switch key {
        case "clock": return showClockWidget
        case "sysmon": return showSystemMonitorWidget
        case "nowplaying": return showNowPlaying
        case "actions": return showQuickActionsWidget
        default: return false
        }
    }

    // MARK: - 时钟与监控与音乐细项

    static var clockUse24Hour: Bool {
        get { defaults.bool(forKey: SettingsKey.clockUse24Hour) }
        set { defaults.set(newValue, forKey: SettingsKey.clockUse24Hour) }
    }

    static var clockShowSeconds: Bool {
        get { defaults.bool(forKey: SettingsKey.clockShowSeconds) }
        set { defaults.set(newValue, forKey: SettingsKey.clockShowSeconds) }
    }

    static var clockShowDate: Bool {
        get { defaults.bool(forKey: SettingsKey.clockShowDate) }
        set { defaults.set(newValue, forKey: SettingsKey.clockShowDate) }
    }

    static var sysmonShowCPU: Bool {
        get { defaults.bool(forKey: SettingsKey.sysmonShowCPU) }
        set { defaults.set(newValue, forKey: SettingsKey.sysmonShowCPU) }
    }

    static var sysmonShowMemory: Bool {
        get { defaults.bool(forKey: SettingsKey.sysmonShowMemory) }
        set { defaults.set(newValue, forKey: SettingsKey.sysmonShowMemory) }
    }

    static var sysmonShowNetwork: Bool {
        get { defaults.bool(forKey: SettingsKey.sysmonShowNetwork) }
        set { defaults.set(newValue, forKey: SettingsKey.sysmonShowNetwork) }
    }

    static var sysmonShowBattery: Bool {
        get { defaults.bool(forKey: SettingsKey.sysmonShowBattery) }
        set { defaults.set(newValue, forKey: SettingsKey.sysmonShowBattery) }
    }

    static var nowPlayingShowTrackButtons: Bool {
        get { defaults.bool(forKey: SettingsKey.nowPlayingShowTrackButtons) }
        set { defaults.set(newValue, forKey: SettingsKey.nowPlayingShowTrackButtons) }
    }

    static var quickActionsShowLabels: Bool {
        get { defaults.bool(forKey: SettingsKey.quickActionsShowLabels) }
        set { defaults.set(newValue, forKey: SettingsKey.quickActionsShowLabels) }
    }

    static var quickActions: [QuickActionItem] {
        get {
            guard let data = defaults.data(forKey: SettingsKey.quickActionsJSON),
                  let decoded = try? JSONDecoder().decode([QuickActionItem].self, from: data)
            else {
                return QuickActionItem.defaultActions
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: SettingsKey.quickActionsJSON)
            }
        }
    }

    // MARK: - 宽度与几何

    static var clockWidgetWidth: Int {
        get { readWidth(key: SettingsKey.clockWidgetWidth, defaultValue: clockWidgetDefaultWidth, range: clockWidgetWidthRange) }
        set { defaults.set(clockWidgetWidthRange.clamp(newValue), forKey: SettingsKey.clockWidgetWidth) }
    }

    static var systemMonitorWidgetWidth: Int {
        get { readWidth(key: SettingsKey.systemMonitorWidgetWidth, defaultValue: systemMonitorWidgetDefaultWidth, range: systemMonitorWidgetWidthRange) }
        set { defaults.set(systemMonitorWidgetWidthRange.clamp(newValue), forKey: SettingsKey.systemMonitorWidgetWidth) }
    }

    static var nowPlayingWidgetWidth: Int {
        get { readWidth(key: SettingsKey.nowPlayingWidgetWidth, defaultValue: nowPlayingWidgetDefaultWidth, range: nowPlayingWidgetWidthRange) }
        set { defaults.set(nowPlayingWidgetWidthRange.clamp(newValue), forKey: SettingsKey.nowPlayingWidgetWidth) }
    }

    static var quickActionsWidgetWidth: Int {
        get { readWidth(key: SettingsKey.quickActionsWidgetWidth, defaultValue: quickActionsWidgetDefaultWidth, range: quickActionsWidgetWidthRange) }
        set { defaults.set(quickActionsWidgetWidthRange.clamp(newValue), forKey: SettingsKey.quickActionsWidgetWidth) }
    }

    static func widgetWidth(for key: String) -> Int {
        switch key {
        case "clock": return clockWidgetWidth
        case "sysmon": return systemMonitorWidgetWidth
        case "nowplaying": return nowPlayingWidgetWidth
        case "actions": return quickActionsWidgetWidth
        default: return 100
        }
    }

    static func widgetWidthRange(for key: String) -> ClosedRange<Int> {
        switch key {
        case "clock": return clockWidgetWidthRange
        case "sysmon": return systemMonitorWidgetWidthRange
        case "nowplaying": return nowPlayingWidgetWidthRange
        case "actions": return quickActionsWidgetWidthRange
        default: return 60 ... 260
        }
    }

    static func setWidgetWidth(_ width: Int, for key: String) {
        let range = widgetWidthRange(for: key)
        // 动态限制：所有已启用组件总宽不能把 Dock 挤破 dockMinWidth
        let otherWidth = allWidgetKeys
            .filter { $0 != key && isWidgetEnabled($0) }
            .reduce(0) { $0 + widgetWidth(for: $1) }
        let enabledCount = allWidgetKeys.filter { isWidgetEnabled($0) }.count
        let safetyMargin = 20 + max(0, enabledCount) * 8
        let dynamicMax = max(range.lowerBound, touchBarContentWidth - dockMinWidth - otherWidth - safetyMargin)
        let clamped = min(max(width, range.lowerBound), min(range.upperBound, dynamicMax))

        switch key {
        case "clock": clockWidgetWidth = clamped
        case "sysmon": systemMonitorWidgetWidth = clamped
        case "nowplaying": nowPlayingWidgetWidth = clamped
        case "actions": quickActionsWidgetWidth = clamped
        default: break
        }
    }

    private static func readWidth(key: String, defaultValue: Int, range: ClosedRange<Int>) -> Int {
        let value = defaults.object(forKey: key) as? Int ?? defaults.integer(forKey: key)
        return range.clamp(value == 0 ? defaultValue : value)
    }

    /// 自定义区域总宽（小部件 + Dock）。优先用实测；否则用经验值顶满到 Control Strip 前的 `<`。
    static var touchBarContentWidth: Int {
        if let measuredContentWidth {
            return measuredContentWidth
        }
        if let saved = defaults.object(forKey: "measuredContentWidth") as? Int, saved >= 500 {
            measuredContentWidth = saved
            return saved
        }
        return showControlStrip ? 820 : 1085
    }

    static func updateMeasuredContentWidth(_ width: Int) {
        let clamped = max(500, min(1100, width))
        guard measuredContentWidth != clamped else { return }
        measuredContentWidth = clamped
        defaults.set(clamped, forKey: "measuredContentWidth")
        DebugLog.write("Settings.measuredContentWidth=\(clamped) persisted")
    }

    /// 切换系统控制条开关时清掉旧实测缓存，避免按宽屏缓存值布局导致右侧被系统隐藏。
    static func invalidateMeasuredContentWidth() {
        measuredContentWidth = nil
        defaults.removeObject(forKey: "measuredContentWidth")
    }

    /// Dock 图标间距（pt）
    static var dockIconSpacing: Int {
        get {
            if defaults.object(forKey: SettingsKey.dockIconSpacing) == nil {
                return 2
            }
            let value = defaults.object(forKey: SettingsKey.dockIconSpacing) as? Int
                ?? defaults.integer(forKey: SettingsKey.dockIconSpacing)
            return dockIconSpacingRange.clamp(value)
        }
        set {
            defaults.set(dockIconSpacingRange.clamp(newValue), forKey: SettingsKey.dockIconSpacing)
        }
    }

    private static var layoutSafetyMargin: Int {
        let enabledCount = allWidgetKeys.filter { isWidgetEnabled($0) }.count
        return 20 + max(0, enabledCount) * 8
    }

    /// 若已启用组件总宽超过「可用总宽 − Dock 下限 − 安全余量」（例如 2016–2019 窄屏或重新打开控制条），
    /// 按比例自动收敛各组件运行时有效宽度，保证最右侧组件与 Dock 永不被系统 hidden（黑屏）。
    static func effectiveWidgetWidth(for key: String) -> Int {
        let raw = widgetWidth(for: key)
        guard isWidgetEnabled(key) else { return raw }
        let maxWidgetsBudget = max(120, touchBarContentWidth - dockMinWidth - layoutSafetyMargin)
        let rawTotal = allWidgetKeys.filter { isWidgetEnabled($0) }.reduce(0) { $0 + widgetWidth(for: $1) }
        guard rawTotal > maxWidgetsBudget, rawTotal > 0 else { return raw }
        let scaled = Int((Double(raw) * Double(maxWidgetsBudget) / Double(rawTotal)).rounded(.down))
        return max(48, scaled)
    }

    /// 当前所有已启用小部件运行时有效宽度之和
    static var totalEnabledWidgetsWidth: Int {
        allWidgetKeys.filter { isWidgetEnabled($0) }.reduce(0) { $0 + effectiveWidgetWidth(for: $1) }
    }

    /// Dock 可视区宽度：吃满「总宽 − 所有启用小部件有效宽 − 项间距安全余量」，避免右侧 item 被系统 hidden（黑屏）。
    static var dockViewportWidth: Int {
        max(dockMinWidth, touchBarContentWidth - totalEnabledWidgetsWidth - layoutSafetyMargin)
    }

    /// 长按二级操作条可视区宽度：操作条独占整条自定义区（不显示左右小部件），
    /// 直接吃满总宽（仅保留 esc 占位安全余量），不扣除小部件宽度。
    static var actionsViewportWidth: Int {
        max(dockMinWidth, touchBarContentWidth - 24)
    }

    // MARK: - Widget 排序与左右位置

    static var widgetOrderKeys: [String] {
        get { defaults.stringArray(forKey: SettingsKey.widgetOrderKeys) ?? [] }
        set { defaults.set(newValue, forKey: SettingsKey.widgetOrderKeys) }
    }

    /// 组件位置："left"（Dock 左侧）/ "right"（Dock 右侧、系统控制条前）。
    static func widgetSide(for key: String) -> String {
        let sides = defaults.dictionary(forKey: SettingsKey.widgetSides) as? [String: String]
        return sides?[key] ?? (key == "actions" ? "right" : "left")
    }

    static func setWidgetSide(_ side: String, for key: String) {
        var sides = (defaults.dictionary(forKey: SettingsKey.widgetSides) as? [String: String]) ?? [:]
        sides[key] = side
        defaults.set(sides, forKey: SettingsKey.widgetSides)
    }

    static func orderedWidgetKeys(_ registered: [String]) -> [String] {
        let saved = widgetOrderKeys
        guard !saved.isEmpty else { return registered }
        var result: [String] = []
        var seen = Set<String>()
        for key in saved where registered.contains(key) && !seen.contains(key) {
            result.append(key)
            seen.insert(key)
        }
        for key in registered where !seen.contains(key) {
            result.append(key)
        }
        return result
    }

    static func saveWidgetOrder(_ keys: [String]) {
        widgetOrderKeys = keys
    }
}

private extension ClosedRange where Bound == Int {
    func clamp(_ value: Int) -> Int {
        Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}
