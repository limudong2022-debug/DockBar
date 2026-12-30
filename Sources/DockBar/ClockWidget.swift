import AppKit

/// Touch Bar 时钟与日期小部件：
/// - 统一键帽主题风格，等宽数字防抖动
/// - 短按切换显示模式（默认设置 / 精确到秒 / 完整日期）
/// - 长按打开系统「日历」应用
final class ClockWidget: NSObject, TouchBarWidget {
    private enum DisplayMode: Int, CaseIterable {
        case standard
        case seconds
        case fullDate
    }

    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.clock")
    private let viewport = FixedWidthTouchBarView()
    private let keycap = ClockKeycapView()
    private var timer: Timer?
    private var displayMode: DisplayMode = .standard
    private var lastRenderedKey = ""

    private lazy var touchBarItem: NSCustomTouchBarItem = {
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = viewport
        return item
    }()

    private enum Metrics {
        static let barHeight: CGFloat = 30
    }

    var id: NSTouchBarItem.Identifier { itemID }
    var widgetKey: String { "clock" }
    var isEnabled: Bool { Settings.showClockWidget }
    var contentView: NSView? { viewport }

    override init() {
        super.init()
        configureViews()
    }

    func start() {
        applyLayout()
        syncTimer()
        refreshText(force: true)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func reload() {
        displayMode = .standard
        applyLayout()
        syncTimer()
        refreshText(force: true)
    }

    func applyLayout() {
        let width = CGFloat(Settings.effectiveWidgetWidth(for: widgetKey))
        viewport.fixedWidth = width
        viewport.fixedHeight = Metrics.barHeight
        viewport.frame = NSRect(x: 0, y: 0, width: width, height: Metrics.barHeight)
        viewport.invalidateIntrinsicContentSize()
        Settings.touchBarTheme.applyKeycapStyle(to: viewport)
        keycap.frame = viewport.bounds
        keycap.theme = Settings.touchBarTheme
        refreshText(force: true)
    }

    func makeItem() -> NSTouchBarItem {
        applyLayout()
        return touchBarItem
    }

    private func configureViews() {
        viewport.onLayout = { [weak self] in
            guard let self else { return }
            self.keycap.frame = self.viewport.bounds
        }
        keycap.onTap = { [weak self] in
            self?.cycleDisplayMode()
        }
        keycap.onLongPress = { [weak self] in
            self?.openCalendar()
        }
        viewport.addSubview(keycap)
        applyLayout()
    }

    private func syncTimer() {
        timer?.invalidate()
        timer = nil
        guard isEnabled else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshText(force: false)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func cycleDisplayMode() {
        let all = DisplayMode.allCases
        let nextIndex = (displayMode.rawValue + 1) % all.count
        displayMode = all[nextIndex]
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        refreshText(force: true)
    }

    private func openCalendar() {
        let url = URL(fileURLWithPath: "/System/Applications/Calendar.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    }

    private func refreshText(force: Bool) {
        let now = Date()
        let (primary, secondary) = formattedStrings(for: now)
        let key = "\(primary)|\(secondary)|\(Settings.touchBarTheme.rawValue)"
        guard force || key != lastRenderedKey else { return }
        lastRenderedKey = key
        keycap.primaryText = primary
        keycap.secondaryText = secondary
        keycap.needsDisplay = true
    }

    private func formattedStrings(for date: Date) -> (String, String) {
        let use24 = Settings.clockUse24Hour
        let showSec = Settings.clockShowSeconds || displayMode == .seconds
        let showDate = Settings.clockShowDate || displayMode == .fullDate

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "zh_CN")
        if use24 {
            timeFormatter.dateFormat = showSec ? "HH:mm:ss" : "HH:mm"
        } else {
            timeFormatter.dateFormat = showSec ? "h:mm:ss a" : "h:mm a"
        }
        let timeStr = timeFormatter.string(from: date)

        guard showDate else {
            return (timeStr, "")
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "zh_CN")
        if displayMode == .fullDate {
            dateFormatter.dateFormat = "yyyy/MM/dd EEE"
            return (dateFormatter.string(from: date), timeStr)
        } else {
            dateFormatter.dateFormat = "M/d EEE"
            return (timeStr, dateFormatter.string(from: date))
        }
    }
}

// MARK: - 时钟绘制与触摸视图

private final class ClockKeycapView: NSView {
    var primaryText = ""
    var secondaryText = ""
    var theme: TouchBarTheme = .graphite
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?

    private var touchActive = false
    private var longPressFired = false
    private var holdTimer: Timer?
    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isPressed {
            theme.highlightBackground.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: theme.keycapCornerRadius, yRadius: theme.keycapCornerRadius).fill()
        }

        let hasSecondary = !secondaryText.isEmpty
        let primaryFontSize: CGFloat = hasSecondary ? 11.5 : 13.5
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: primaryFontSize, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.96)
        ]

        let pSize = (primaryText as NSString).size(withAttributes: primaryAttrs)
        if hasSecondary {
            let secondaryAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8.0, weight: .medium),
                .foregroundColor: theme.accentColor.withAlphaComponent(0.90)
            ]
            let sSize = (secondaryText as NSString).size(withAttributes: secondaryAttrs)
            let totalH = pSize.height + sSize.height - 1.5
            let baseY = (bounds.height - totalH) / 2
            (secondaryText as NSString).draw(
                at: NSPoint(x: max(4, (bounds.width - sSize.width) / 2), y: baseY),
                withAttributes: secondaryAttrs
            )
            (primaryText as NSString).draw(
                at: NSPoint(x: max(4, (bounds.width - pSize.width) / 2), y: baseY + sSize.height - 1.5),
                withAttributes: primaryAttrs
            )
        } else {
            (primaryText as NSString).draw(
                at: NSPoint(x: max(4, (bounds.width - pSize.width) / 2), y: (bounds.height - pSize.height) / 2),
                withAttributes: primaryAttrs
            )
        }
    }

    // MARK: - Touch / Mouse

    override func touchesBegan(with event: NSEvent) {
        beginPress()
    }

    override func touchesMoved(with event: NSEvent) {
        guard touchActive, let touch = event.touches(for: self).first else { return }
        if !bounds.insetBy(dx: -8, dy: -8).contains(touch.location(in: self)) {
            cancelPress()
        }
    }

    override func touchesEnded(with event: NSEvent) {
        endPress()
    }

    override func touchesCancelled(with event: NSEvent) {
        cancelPress()
    }

    override func mouseDown(with event: NSEvent) {
        beginPress()
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            endPress()
        } else {
            cancelPress()
        }
    }

    private func beginPress() {
        touchActive = true
        longPressFired = false
        isPressed = true
        holdTimer?.invalidate()
        let timer = Timer(timeInterval: 0.45, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.longPressFired = true
            self.isPressed = false
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            self.onLongPress?()
        }
        holdTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endPress() {
        defer {
            touchActive = false
            isPressed = false
            holdTimer?.invalidate()
            holdTimer = nil
        }
        guard touchActive else { return }
        if longPressFired {
            longPressFired = false
            return
        }
        onTap?()
    }

    private func cancelPress() {
        touchActive = false
        longPressFired = false
        isPressed = false
        holdTimer?.invalidate()
        holdTimer = nil
    }
}
