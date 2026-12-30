import AppKit

/// Touch Bar 快捷操作栏小部件：
/// - 固定宽度轨道内横向滚动，支持自由添加内置操作、Shell、AppleScript、网址、应用
/// - 仅叶按钮开启 `.direct` 触摸，保持 NSScrollView 滑动丝滑不黑屏
final class QuickActionsWidget: NSObject, TouchBarWidget {
    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.actions")
    private let viewport = FixedWidthTouchBarView()
    private let scrollView = NSScrollView()
    private let stackView = NSStackView()

    private lazy var touchBarItem: NSCustomTouchBarItem = {
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = viewport
        return item
    }()

    private enum Metrics {
        static let barHeight: CGFloat = 30
        static let spacing: CGFloat = 4
    }

    var id: NSTouchBarItem.Identifier { itemID }
    var widgetKey: String { "actions" }
    var isEnabled: Bool { Settings.showQuickActionsWidget }
    var contentView: NSView? { viewport }

    override init() {
        super.init()
        configureViews()
    }

    func start() {
        rebuild()
    }

    func stop() {}

    func reload() {
        rebuild()
    }

    func applyLayout() {
        rebuild()
    }

    func makeItem() -> NSTouchBarItem {
        rebuild()
        return touchBarItem
    }

    private func configureViews() {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = Metrics.spacing
        stackView.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)

        scrollView.documentView = stackView
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.autoresizingMask = [.width, .height]

        viewport.wantsLayer = false
        viewport.onLayout = { [weak self] in
            guard let self else { return }
            self.scrollView.frame = self.viewport.bounds
        }
        viewport.addSubview(scrollView)
        rebuild()
    }

    private func rebuild() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let actions = Settings.quickActions
        let showLabels = Settings.quickActionsShowLabels
        let theme = Settings.touchBarTheme

        for item in actions {
            let btn = QuickActionKeyButton(item: item, showLabel: showLabels, theme: theme)
            btn.onTap = {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                QuickActionRunner.run(item)
            }
            stackView.addArrangedSubview(btn)
        }

        stackView.layoutSubtreeIfNeeded()
        let width = CGFloat(Settings.effectiveWidgetWidth(for: widgetKey))
        let contentWidth = max(stackView.fittingSize.width + 4, width)
        stackView.setFrameSize(NSSize(width: contentWidth, height: Metrics.barHeight))
        viewport.fixedWidth = width
        viewport.fixedHeight = Metrics.barHeight
        viewport.frame = NSRect(x: 0, y: 0, width: width, height: Metrics.barHeight)
        viewport.invalidateIntrinsicContentSize()
        scrollView.frame = viewport.bounds
    }
}

// MARK: - 单个快捷操作键帽按钮

private final class QuickActionKeyButton: NSView {
    var onTap: (() -> Void)?

    private let item: QuickActionItem
    private let showLabel: Bool
    private let theme: TouchBarTheme
    private let buttonWidth: CGFloat
    private var touchActive = false
    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    private enum Layout {
        static let height: CGFloat = 30
        static let iconOnlyWidth: CGFloat = 28
    }

    init(item: QuickActionItem, showLabel: Bool, theme: TouchBarTheme) {
        self.item = item
        self.showLabel = showLabel
        self.theme = theme
        if showLabel, !item.title.isEmpty {
            let labelWidth = (item.title as NSString).size(
                withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium)]
            ).width
            self.buttonWidth = max(50, ceil(22 + labelWidth + 8))
        } else {
            self.buttonWidth = Layout.iconOnlyWidth
        }
        super.init(frame: NSRect(x: 0, y: 0, width: buttonWidth, height: Layout.height))
        allowedTouchTypes = [.direct]
        // 无框铺满高度，图标直接放大到 15.5pt，更清晰且省空间
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 5
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: buttonWidth),
            heightAnchor.constraint(equalToConstant: Layout.height)
        ])
        toolTip = "\(item.title) — \(item.subtitle)"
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

        let symbolColor = isPressed ? theme.accentColor : NSColor.white.withAlphaComponent(0.95)
        let ptSize: CGFloat = showLabel ? 13.5 : 15.5
        let symbol = tintedSymbol(named: item.symbolName, pointSize: ptSize, color: symbolColor)
            ?? tintedSymbol(named: "bolt.fill", pointSize: ptSize, color: symbolColor)

        if showLabel, !item.title.isEmpty {
            if let symbol {
                let sz = symbol.size
                symbol.draw(
                    in: NSRect(x: 4, y: (bounds.height - sz.height) / 2, width: sz.width, height: sz.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0
                )
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let tSize = (item.title as NSString).size(withAttributes: attrs)
            (item.title as NSString).draw(
                at: NSPoint(x: 22, y: (bounds.height - tSize.height) / 2),
                withAttributes: attrs
            )
        } else if let symbol {
            let sz = symbol.size
            symbol.draw(
                in: NSRect(
                    x: (bounds.width - sz.width) / 2,
                    y: (bounds.height - sz.height) / 2,
                    width: sz.width,
                    height: sz.height
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
        }
    }

    override func touchesBegan(with event: NSEvent) {
        touchActive = true
        isPressed = true
    }

    override func touchesMoved(with event: NSEvent) {
        guard touchActive, let touch = event.touches(for: self).first else { return }
        if !bounds.insetBy(dx: -8, dy: -8).contains(touch.location(in: self)) {
            touchActive = false
            isPressed = false
        }
    }

    override func touchesEnded(with event: NSEvent) {
        defer {
            touchActive = false
            isPressed = false
        }
        guard touchActive else { return }
        onTap?()
    }

    override func touchesCancelled(with event: NSEvent) {
        touchActive = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        touchActive = true
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            touchActive = false
            isPressed = false
        }
        guard touchActive else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onTap?()
        }
    }
}
