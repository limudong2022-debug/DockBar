import AppKit

/// Touch Bar 时钟与日期小部件（无框全高大字版）：
/// - 去掉多余键帽边框与留白，直接铺满 30pt Touch Bar 全高，显示面积最大化
/// - 短按切换显示模式（常规 / 精确到秒 / 完整日期）
/// - 长按打开系统「日历」应用
final class ClockWidget: NSObject, TouchBarWidget {
    private enum DisplayMode: Int, CaseIterable {
        case standard
        case seconds
        case fullDate
    }

    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.clock")
    private let viewport = FixedWidthTouchBarView()
    private let canvas = ClockCanvasView()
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
        // 无框铺满 OLED Touch Bar，不画多余底块
        viewport.wantsLayer = true
        viewport.layer?.backgroundColor = NSColor.clear.cgColor
        viewport.layer?.borderWidth = 0
        canvas.frame = viewport.bounds
        canvas.theme = Settings.touchBarTheme
        refreshText(force: true)
    }

    func makeItem() -> NSTouchBarItem {
        applyLayout()
        return touchBarItem
    }

    private func configureViews() {
        viewport.onLayout = { [weak self] in
            guard let self else { return }
            self.canvas.frame = self.viewport.bounds
        }
        canvas.onTap = { [weak self] in
            self?.cycleDisplayMode()
        }
        canvas.onLongPress = { [weak self] in
            self?.openCalendar()
        }
        viewport.addSubview(canvas)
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
        canvas.primaryText = primary
        canvas.secondaryText = secondary
        canvas.needsDisplay = true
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
            timeFormatter.dateFormat = showSec ? "h:mm:ss" : "h:mm a"
        }
        let timeStr = timeFormatter.string(from: date)

        guard showDate else {
            return (timeStr, "")
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "zh_CN")
        if displayMode == .fullDate {
            dateFormatter.dateFormat = "yy/M/d EEE"
            return (dateFormatter.string(from: date), timeStr)
        } else {
            dateFormatter.dateFormat = "M/d EEE"
            return (timeStr, dateFormatter.string(from: date))
        }
    }
}

// MARK: - 无框全高时钟绘制视图

private final class ClockCanvasView: NSView {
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
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }

        let hasSecondary = !secondaryText.isEmpty
        // 按宽度自适应最大字号，确保在窄轨下也不被截断同时尽量填满 30pt 全高
        let basePrimarySize: CGFloat = hasSecondary ? 15.5 : 19.0
        let primarySize = fittedFontSize(text: primaryText, startSize: basePrimarySize, minSize: 11.5, maxWidth: bounds.width - 2, weight: .bold, monospaced: true)
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: primarySize, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let pSize = (primaryText as NSString).size(withAttributes: primaryAttrs)

        if hasSecondary {
            let secSize = fittedFontSize(text: secondaryText, startSize: 10.5, minSize: 8.5, maxWidth: bounds.width - 2, weight: .semibold, monospaced: false)
            let secondaryAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: secSize, weight: .semibold),
                .foregroundColor: theme.accentColor
            ]
            let sSize = (secondaryText as NSString).size(withAttributes: secondaryAttrs)
            // 紧密排布吃满 30pt 全高（上方大号时间，下方清晰日期星期）
            let lineGap: CGFloat = -2.0
            let totalH = pSize.height + sSize.height + lineGap
            let baseY = max(0, (bounds.height - totalH) / 2)
            (secondaryText as NSString).draw(
                at: NSPoint(x: max(1, (bounds.width - sSize.width) / 2), y: baseY),
                withAttributes: secondaryAttrs
            )
            (primaryText as NSString).draw(
                at: NSPoint(x: max(1, (bounds.width - pSize.width) / 2), y: baseY + sSize.height + lineGap),
                withAttributes: primaryAttrs
            )
        } else {
            (primaryText as NSString).draw(
                at: NSPoint(x: max(1, (bounds.width - pSize.width) / 2), y: (bounds.height - pSize.height) / 2),
                withAttributes: primaryAttrs
            )
        }
    }

    private func fittedFontSize(
        text: String,
        startSize: CGFloat,
        minSize: CGFloat,
        maxWidth: CGFloat,
        weight: NSFont.Weight,
        monospaced: Bool
    ) -> CGFloat {
        var size = startSize
        while size > minSize {
            let font = monospaced
                ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                : NSFont.systemFont(ofSize: size, weight: weight)
            let w = (text as NSString).size(withAttributes: [.font: font]).width
            if w <= maxWidth { return size }
            size -= 0.5
        }
        return minSize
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
