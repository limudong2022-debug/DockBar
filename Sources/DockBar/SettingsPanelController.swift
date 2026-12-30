import AppKit

/// 运行时接入 macOS 26+ 系统玻璃材质（Liquid Glass），旧系统自动回退为窗口背景毛玻璃。
private enum GlassSurface {
    static var available: Bool { NSClassFromString("NSGlassEffectView") != nil }

    static func host(content: NSView) -> NSView {
        if let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .windowBackground
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: effect.topAnchor),
            content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effect.trailingAnchor)
        ])
        return effect
    }
}

/// DockBar 个性化设置面板：
/// - 通用：Dock 显示 + 四大组件总开关 + 系统权限
/// - 布局与外观：自由拖拽分区画布（所有组件可改宽/排序/左右切换）+ 统一键帽主题 + 图标间距
/// - 组件配置：时钟 / 系统监控 / 音乐播放精细开关
/// - 快捷操作：内置系统操作 + 自定义 Shell / AppleScript / 网址 / 应用增删改查
final class SettingsPanelController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private weak var dock: DockBarController?
    private var window: NSWindow?
    private var navRows: [NavRowView] = []
    private let accent = NSColor.controlAccentColor

    // MARK: 通用开关
    private let enabledSwitch = NSSwitch()
    private let runningOnlySwitch = NSSwitch()
    private let hideFinderSwitch = NSSwitch()
    private let showTrashSwitch = NSSwitch()
    private let showControlStripSwitch = NSSwitch()

    private let showClockSwitch = NSSwitch()
    private let showSysmonSwitch = NSSwitch()
    private let showNowPlayingSwitch = NSSwitch()
    private let showQuickActionsSwitch = NSSwitch()
    private let showSystemControlsSwitch = NSSwitch()

    // MARK: 组件精细配置开关
    private let clock24HourSwitch = NSSwitch()
    private let clockSecondsSwitch = NSSwitch()
    private let clockDateSwitch = NSSwitch()

    private let sysmonCPUSwitch = NSSwitch()
    private let sysmonMemorySwitch = NSSwitch()
    private let sysmonNetworkSwitch = NSSwitch()
    private let sysmonBatterySwitch = NSSwitch()

    private let nowPlayingButtonsSwitch = NSSwitch()
    private let quickActionsLabelsSwitch = NSSwitch()

    // MARK: 布局与主题控件
    private let layoutStrip = TouchBarLayoutStripView()
    private let layoutValueLabel = NSTextField(labelWithString: "")
    private let spacingSlider = NSSlider()
    private let spacingValueLabel = NSTextField(labelWithString: "")
    private let themeControl = NSSegmentedControl()

    // MARK: 快捷操作列表控件
    private let actionsScroll = NSScrollView()
    private let actionsTable = NSTableView()
    private let addActionButton = NSButton(title: "新增…", target: nil, action: nil)
    private let editActionButton = NSButton(title: "编辑…", target: nil, action: nil)
    private let testActionButton = NSButton(title: "测试", target: nil, action: nil)
    private let moveUpActionButton = NSButton(title: "上移", target: nil, action: nil)
    private let moveDownActionButton = NSButton(title: "下移", target: nil, action: nil)
    private let deleteActionButton = NSButton(title: "删除", target: nil, action: nil)
    private let resetActionsButton = NSButton(title: "恢复默认", target: nil, action: nil)
    private var quickActions: [QuickActionItem] = []

    // MARK: 侧边栏底部状态
    private let statusFooterLabel = NSTextField(labelWithString: "")
    private let versionFooterLabel = NSTextField(labelWithString: "")
    private let tabView = NSTabView()

    init(dock: DockBarController) {
        self.dock = dock
        super.init()
    }

    func show() {
        let win = window ?? makeWindow()
        window = win
        reloadFromSettings()
        reloadQuickActionsTable()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.center()
        DebugLog.write(
            "settingsPanel.visible=\(win.isVisible) enabled=\(Settings.enabled) widgets=\(Settings.totalEnabledWidgetsWidth) dock=\(Settings.dockViewportWidth) theme=\(Settings.touchBarTheme.rawValue)"
        )
    }

    // MARK: - 窗口骨架

    private func makeWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 530),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "DockBar 设置"
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.minSize = NSSize(width: 640, height: 450)

        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        let backdrop = GlassSurface.host(content: root)

        let sidebar = NSView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)

        let appTitle = NSTextField(labelWithString: "DockBar")
        appTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        appTitle.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(appTitle)

        let navs: [(String, String)] = [
            ("通用", "gearshape"),
            ("布局与外观", "slider.horizontal.3"),
            ("组件配置", "square.grid.2x2"),
            ("快捷操作", "bolt.fill")
        ]
        for (i, nav) in navs.enumerated() {
            let row = makeNavRow(title: nav.0, icon: nav.1, index: i)
            row.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(row)
            navRows.append(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
                row.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 82 + CGFloat(i) * 38),
                row.heightAnchor.constraint(equalToConstant: 30)
            ])
        }

        let footerSeparator = AppearanceAwareLine()
        footerSeparator.wantsLayer = true
        footerSeparator.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(footerSeparator)

        statusFooterLabel.font = .systemFont(ofSize: 10)
        statusFooterLabel.textColor = .secondaryLabelColor
        statusFooterLabel.lineBreakMode = .byTruncatingTail
        statusFooterLabel.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(statusFooterLabel)

        versionFooterLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        versionFooterLabel.textColor = .secondaryLabelColor
        versionFooterLabel.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(versionFooterLabel)

        tabView.tabViewType = .noTabsNoBorder
        tabView.translatesAutoresizingMaskIntoConstraints = false
        tabView.addTabViewItem(makeTab(id: "general", label: "通用", page: makeGeneralPage()))
        tabView.addTabViewItem(makeTab(id: "layout", label: "布局与外观", page: makeLayoutPage()))
        tabView.addTabViewItem(makeTab(id: "widgets", label: "组件配置", page: makeWidgetsConfigPage()))
        tabView.addTabViewItem(makeTab(id: "actions", label: "快捷操作", page: makeQuickActionsPage()))
        root.addSubview(tabView)

        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 176),

            appTitle.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 46),
            appTitle.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),

            footerSeparator.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            footerSeparator.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            footerSeparator.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -46),
            footerSeparator.heightAnchor.constraint(equalToConstant: 1),

            statusFooterLabel.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            statusFooterLabel.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            statusFooterLabel.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -30),

            versionFooterLabel.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            versionFooterLabel.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -12),

            tabView.topAnchor.constraint(equalTo: root.topAnchor, constant: 38),
            tabView.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 20),
            tabView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            tabView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])

        win.contentView = backdrop

        wireToggles()
        wireLayoutControls()
        configureActionsTable()
        wireQuickActionButtons()
        selectNav(0)
        return win
    }

    private func makeTab(id: String, label: String, page: NSView) -> NSTabViewItem {
        let item = NSTabViewItem(identifier: id)
        item.label = label
        item.view = page
        return item
    }

    // MARK: - 侧边栏导航

    private final class NavRowView: NSView {
        var onSelect: (() -> Void)?
        var rowIndex: Int = -1
        private var isSelectedRow = false
        private var isHovered = false
        private var accentColor: NSColor = .controlAccentColor
        private var tracking: NSTrackingArea?
        let iconView = NSImageView()
        let titleLabel = NSTextField(labelWithString: "")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerRadius = 7
            translatesAutoresizingMaskIntoConstraints = false
            iconView.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(iconView)
            addSubview(titleLabel)
            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
            let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
            addGestureRecognizer(click)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            applyBackground()
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            applyBackground()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyBackground()
        }

        private func applyBackground() {
            if isSelectedRow {
                layer?.backgroundColor = accentColor.cgColor
            } else {
                layer?.backgroundColor = isHovered
                    ? NSColor.labelColor.withAlphaComponent(0.06).cgColor
                    : NSColor.clear.cgColor
            }
        }

        @objc private func clicked() { onSelect?() }

        func setSelected(_ selected: Bool, accent: NSColor) {
            isSelectedRow = selected
            accentColor = accent
            applyBackground()
            titleLabel.textColor = selected ? .white : .labelColor
            iconView.contentTintColor = selected ? .white : .secondaryLabelColor
        }
    }

    private func makeNavRow(title: String, icon: String, index: Int) -> NavRowView {
        let row = NavRowView()
        row.rowIndex = index
        row.iconView.image = tintedSymbol(named: icon, pointSize: 12, color: .secondaryLabelColor)
        row.titleLabel.stringValue = title
        row.onSelect = { [weak self] in self?.selectNav(index) }
        return row
    }

    private func selectNav(_ index: Int) {
        for (i, row) in navRows.enumerated() {
            row.setSelected(i == index, accent: accent)
        }
        tabView.selectTabViewItem(at: index)
    }

    // MARK: - 页面与卡片构建

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func makeRow(
        icon: String,
        title: String? = nil,
        titleColor: NSColor = .labelColor,
        custom: NSView? = nil,
        accessory: NSView? = nil
    ) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: tintedSymbol(named: icon, pointSize: 12, color: accent) ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        row.addArrangedSubview(iconView)
        if let title {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 13)
            label.textColor = titleColor
            row.addArrangedSubview(label)
        }
        if let custom {
            row.addArrangedSubview(custom)
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(spacer)
        if let accessory {
            row.addArrangedSubview(accessory)
        }
        return row
    }

    private final class AppearanceAwareCard: NSView {
        override var wantsUpdateLayer: Bool { true }
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        override func updateLayer() {
            layer?.cornerRadius = 10
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    private final class AppearanceAwareLine: NSView {
        override var wantsUpdateLayer: Bool { true }
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        override func updateLayer() {
            layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
    }

    private final class FlippedClipDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    private func makeCard(rows: [(NSView, CGFloat)]) -> NSView {
        let card = AppearanceAwareCard()
        card.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4)
        ])

        for (i, entry) in rows.enumerated() {
            let row = entry.0
            stack.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalTo: stack.widthAnchor),
                row.heightAnchor.constraint(equalToConstant: entry.1)
            ])
            if i < rows.count - 1 {
                let wrapper = NSView()
                wrapper.translatesAutoresizingMaskIntoConstraints = false
                let line = AppearanceAwareLine()
                line.wantsLayer = true
                line.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(line)
                stack.addArrangedSubview(wrapper)
                NSLayoutConstraint.activate([
                    wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor),
                    wrapper.heightAnchor.constraint(equalToConstant: 1),
                    line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 26),
                    line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    line.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
                    line.heightAnchor.constraint(equalToConstant: 1)
                ])
            }
        }
        return card
    }

    /// 自动支持垂直滚动的页面容器，确保所有设置项在小屏 MacBook Pro 上也能完整访问。
    private func scrollablePage(_ views: [NSView]) -> NSView {
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedClipDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        views.forEach { stack.addArrangedSubview($0) }
        for view in views where !(view is NSTextField) {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        doc.addSubview(stack)
        scroll.documentView = doc

        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -10)
        ])
        return scroll
    }

    // MARK: - 4 个设置页

    private func makeGeneralPage() -> NSView {
        let permissionsRow = makeRow(icon: "lock.shield", title: "检查切换权限…", titleColor: accent)
        permissionsRow.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(checkPermissions)))

        let quitRow = makeRow(icon: "power", title: "退出 DockBar", titleColor: .systemRed)
        quitRow.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(quitApp)))

        return scrollablePage([
            sectionLabel("Dock 显示"),
            makeCard(rows: [
                (makeRow(icon: "dock.rectangle", title: "在 Touch Bar 上显示 Dock", accessory: enabledSwitch), 36),
                (makeRow(icon: "rectangle.stack", title: "只显示正在运行的 App", accessory: runningOnlySwitch), 36),
                (makeRow(icon: "macwindow", title: "隐藏 Finder", accessory: hideFinderSwitch), 36),
                (makeRow(icon: "trash", title: "显示废纸篓", accessory: showTrashSwitch), 36),
                (makeRow(icon: "slider.horizontal.3", title: "右侧保留系统控制条（音量/亮度等）", accessory: showControlStripSwitch), 36)
            ]),
            sectionLabel("Touch Bar 小部件"),
            makeCard(rows: [
                (makeRow(icon: "clock", title: "时钟与日期（无框大字）", accessory: showClockSwitch), 36),
                (makeRow(icon: "cpu", title: "系统监控（CPU / 内存 / 网速 / 电量）", accessory: showSysmonSwitch), 36),
                (makeRow(icon: "music.note", title: "正在播放（音乐）", accessory: showNowPlayingSwitch), 36),
                (makeRow(icon: "bolt.fill", title: "快捷操作栏", accessory: showQuickActionsSwitch), 36),
                (makeRow(icon: "sun.max.fill", title: "内置系统控制（亮度 / 音量 / 静音，替代原生控制条）", accessory: showSystemControlsSwitch), 36)
            ]),
            sectionLabel("系统"),
            makeCard(rows: [
                (permissionsRow, 36),
                (quitRow, 36)
            ])
        ])
    }

    private func makeLayoutPage() -> NSView {
        layoutValueLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        layoutValueLabel.textColor = .secondaryLabelColor
        layoutValueLabel.lineBreakMode = .byTruncatingMiddle

        spacingValueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        spacingValueLabel.textColor = .secondaryLabelColor

        let stripCard = makeCard(rows: [
            (makeRow(icon: "hand.draw", title: "拖色块边缘改任意组件宽度；拖色块本体换顺序或跨 Dock 换左右侧"), 28),
            (layoutStrip, 48),
            (makeRow(icon: "ruler", custom: layoutValueLabel), 24)
        ])

        let themeRow = makeRow(icon: "paintbrush", title: "键帽主题", accessory: themeControl)
        let spacingRow = makeRow(icon: "arrow.left.and.right", title: "Dock 图标间距", custom: spacingSlider, accessory: spacingValueLabel)

        return scrollablePage([
            sectionLabel("Touch Bar 分区与宽度"),
            stripCard,
            sectionLabel("视觉与间距"),
            makeCard(rows: [
                (themeRow, 38),
                (spacingRow, 36)
            ])
        ])
    }

    private func makeWidgetsConfigPage() -> NSView {
        let musicTip = NSTextField(labelWithString: "音乐手势：短按播放/暂停 · 左滑下一首 · 右滑上一首 · 长按跳回播放器")
        musicTip.font = .systemFont(ofSize: 11)
        musicTip.textColor = .secondaryLabelColor

        let monitorTip = NSTextField(labelWithString: "监控与时钟交互：短按切换显示视图 · 长按分别打开「活动监视器」或「日历」")
        monitorTip.font = .systemFont(ofSize: 11)
        monitorTip.textColor = .secondaryLabelColor

        return scrollablePage([
            sectionLabel("时钟与日期"),
            makeCard(rows: [
                (makeRow(icon: "clock.badge.checkmark", title: "使用 24 小时制", accessory: clock24HourSwitch), 36),
                (makeRow(icon: "stopwatch", title: "常驻显示秒数", accessory: clockSecondsSwitch), 36),
                (makeRow(icon: "calendar", title: "显示日期与星期", accessory: clockDateSwitch), 36)
            ]),
            sectionLabel("系统监控指标"),
            makeCard(rows: [
                (makeRow(icon: "cpu", title: "显示 CPU 占用率", accessory: sysmonCPUSwitch), 36),
                (makeRow(icon: "memorychip", title: "显示内存占用率", accessory: sysmonMemorySwitch), 36),
                (makeRow(icon: "network", title: "显示实时下载网速", accessory: sysmonNetworkSwitch), 36),
                (makeRow(icon: "battery.100", title: "显示电池电量与充电状态", accessory: sysmonBatterySwitch), 36)
            ]),
            monitorTip,
            sectionLabel("音乐播放"),
            makeCard(rows: [
                (makeRow(icon: "backward.end.alt.fill", title: "在音乐组件右侧显示 ⏮ / ⏭ 切歌按钮", accessory: nowPlayingButtonsSwitch), 36)
            ]),
            musicTip
        ])
    }

    private func makeQuickActionsPage() -> NSView {
        let listRow = makeRow(icon: "list.bullet", custom: actionsScroll)
        NSLayoutConstraint.activate([
            actionsScroll.widthAnchor.constraint(equalTo: listRow.widthAnchor, constant: -26),
            actionsScroll.heightAnchor.constraint(equalToConstant: 196)
        ])

        let leftBtns = NSStackView(views: [addActionButton, editActionButton, testActionButton, deleteActionButton])
        leftBtns.orientation = .horizontal
        leftBtns.spacing = 6
        leftBtns.translatesAutoresizingMaskIntoConstraints = false

        let rightBtns = NSStackView(views: [moveUpActionButton, moveDownActionButton, resetActionsButton])
        rightBtns.orientation = .horizontal
        rightBtns.spacing = 6
        rightBtns.translatesAutoresizingMaskIntoConstraints = false

        let hint = NSTextField(labelWithString: "支持添加内置系统操作、Shell 命令、AppleScript、网址或应用；拖动「布局与外观」里的「快捷」色块可调宽度。")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 2
        hint.lineBreakMode = .byWordWrapping

        return scrollablePage([
            sectionLabel("显示选项"),
            makeCard(rows: [
                (makeRow(icon: "tag", title: "按钮上同时显示文字标签（关闭时为紧凑图标）", accessory: quickActionsLabelsSwitch), 36)
            ]),
            sectionLabel("快捷按钮列表"),
            makeCard(rows: [
                (listRow, 208),
                (makeRow(icon: "plus.circle", custom: leftBtns), 36),
                (makeRow(icon: "arrow.up.arrow.down", custom: rightBtns), 36)
            ]),
            hint
        ])
    }

    // MARK: - 事件绑定

    private func wireToggles() {
        let map: [(NSSwitch, Int)] = [
            (enabledSwitch, 1),
            (runningOnlySwitch, 2),
            (hideFinderSwitch, 3),
            (showTrashSwitch, 4),
            (showControlStripSwitch, 5),
            (showClockSwitch, 10),
            (showSysmonSwitch, 11),
            (showNowPlayingSwitch, 12),
            (showQuickActionsSwitch, 13),
            (showSystemControlsSwitch, 14),
            (clock24HourSwitch, 20),
            (clockSecondsSwitch, 21),
            (clockDateSwitch, 22),
            (sysmonCPUSwitch, 30),
            (sysmonMemorySwitch, 31),
            (sysmonNetworkSwitch, 32),
            (sysmonBatterySwitch, 33),
            (nowPlayingButtonsSwitch, 40),
            (quickActionsLabelsSwitch, 50)
        ]
        for (sw, tag) in map {
            sw.tag = tag
            sw.target = self
            sw.action = #selector(toggleChanged(_:))
        }
    }

    private func wireLayoutControls() {
        layoutStrip.translatesAutoresizingMaskIntoConstraints = false
        layoutStrip.onWidgetWidthChanged = { [weak self] key, width in
            self?.applyWidgetWidth(key: key, width: width, present: false)
        }
        layoutStrip.onWidgetWidthCommitted = { [weak self] key, width in
            self?.applyWidgetWidth(key: key, width: width, present: true)
        }
        layoutStrip.onLayoutCommitted = { [weak self] in
            self?.dock?.reloadWidgets()
            self?.refreshValueLabels()
        }

        let themes = TouchBarTheme.allCases
        themeControl.segmentCount = themes.count
        themeControl.segmentStyle = .rounded
        themeControl.trackingMode = .selectOne
        for (i, theme) in themes.enumerated() {
            themeControl.setLabel(theme.displayName, forSegment: i)
        }
        themeControl.target = self
        themeControl.action = #selector(themeChanged(_:))

        spacingSlider.minValue = Double(Settings.dockIconSpacingRange.lowerBound)
        spacingSlider.maxValue = Double(Settings.dockIconSpacingRange.upperBound)
        spacingSlider.isContinuous = true
        spacingSlider.target = self
        spacingSlider.action = #selector(spacingSliderChanged(_:))
        spacingSlider.translatesAutoresizingMaskIntoConstraints = false
        spacingSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
    }

    private func configureActionsTable() {
        actionsTable.dataSource = self
        actionsTable.delegate = self
        actionsTable.rowHeight = 32
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        col.title = ""
        actionsTable.addTableColumn(col)
        actionsTable.headerView = nil
        actionsTable.allowsMultipleSelection = false
        actionsTable.backgroundColor = .clear
        actionsTable.doubleAction = #selector(editQuickAction)
        actionsTable.target = self

        actionsScroll.documentView = actionsTable
        actionsScroll.hasVerticalScroller = true
        actionsScroll.borderType = .noBorder
        actionsScroll.backgroundColor = .clear
        actionsScroll.drawsBackground = false
        actionsScroll.translatesAutoresizingMaskIntoConstraints = false
    }

    private func wireQuickActionButtons() {
        let buttons: [(NSButton, Selector)] = [
            (addActionButton, #selector(addQuickAction)),
            (editActionButton, #selector(editQuickAction)),
            (testActionButton, #selector(testQuickAction)),
            (deleteActionButton, #selector(deleteQuickAction)),
            (moveUpActionButton, #selector(moveQuickActionUp)),
            (moveDownActionButton, #selector(moveQuickActionDown)),
            (resetActionsButton, #selector(resetQuickActions))
        ]
        for (btn, sel) in buttons {
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.target = self
            btn.action = sel
            btn.translatesAutoresizingMaskIntoConstraints = false
        }
    }

    // MARK: - 状态同步

    private func reloadFromSettings() {
        let available = TouchBarBridge.isAvailable
        enabledSwitch.isEnabled = available
        enabledSwitch.state = available && Settings.enabled ? .on : .off

        runningOnlySwitch.state = Settings.showPinned ? .off : .on
        hideFinderSwitch.state = Settings.hideFinder ? .on : .off
        showTrashSwitch.state = Settings.showTrash ? .on : .off
        showControlStripSwitch.state = Settings.showControlStrip ? .on : .off

        showClockSwitch.state = Settings.showClockWidget ? .on : .off
        showSysmonSwitch.state = Settings.showSystemMonitorWidget ? .on : .off
        showNowPlayingSwitch.state = Settings.showNowPlaying ? .on : .off
        showQuickActionsSwitch.state = Settings.showQuickActionsWidget ? .on : .off
        showSystemControlsSwitch.state = Settings.showSystemControlsWidget ? .on : .off

        clock24HourSwitch.state = Settings.clockUse24Hour ? .on : .off
        clockSecondsSwitch.state = Settings.clockShowSeconds ? .on : .off
        clockDateSwitch.state = Settings.clockShowDate ? .on : .off

        sysmonCPUSwitch.state = Settings.sysmonShowCPU ? .on : .off
        sysmonMemorySwitch.state = Settings.sysmonShowMemory ? .on : .off
        sysmonNetworkSwitch.state = Settings.sysmonShowNetwork ? .on : .off
        sysmonBatterySwitch.state = Settings.sysmonShowBattery ? .on : .off

        nowPlayingButtonsSwitch.state = Settings.nowPlayingShowTrackButtons ? .on : .off
        quickActionsLabelsSwitch.state = Settings.quickActionsShowLabels ? .on : .off

        if let idx = TouchBarTheme.allCases.firstIndex(of: Settings.touchBarTheme) {
            themeControl.selectedSegment = idx
        }
        spacingSlider.doubleValue = Double(Settings.dockIconSpacing)
        refreshValueLabels()

        statusFooterLabel.stringValue = "触控栏模式：\(TouchBarSetup.modeDescription)"
        versionFooterLabel.stringValue = AppVersion.detailLine
    }

    private func refreshValueLabels() {
        var parts: [String] = []
        if Settings.showClockWidget { parts.append("时钟 \(Settings.clockWidgetWidth)") }
        if Settings.showSystemMonitorWidget { parts.append("监控 \(Settings.systemMonitorWidgetWidth)") }
        if Settings.showNowPlaying { parts.append("音乐 \(Settings.nowPlayingWidgetWidth)") }
        if Settings.showQuickActionsWidget { parts.append("快捷 \(Settings.quickActionsWidgetWidth)") }
        if Settings.showSystemControlsWidget { parts.append("控制 \(Settings.systemControlsWidgetWidth)") }
        parts.append("Dock \(Settings.dockViewportWidth)")
        layoutValueLabel.stringValue = parts.joined(separator: " · ") + "（总宽 \(Settings.touchBarContentWidth)pt）"
        spacingValueLabel.stringValue = "\(Settings.dockIconSpacing)pt"
        layoutStrip.needsDisplay = true
    }

    private func applyWidgetWidth(key: String, width: CGFloat, present: Bool) {
        Settings.setWidgetWidth(Int(width.rounded()), for: key)
        refreshValueLabels()
        dock?.applyWidthsFromSettings(present: present)
    }

    @objc private func themeChanged(_ sender: NSSegmentedControl) {
        let all = TouchBarTheme.allCases
        let idx = sender.selectedSegment
        guard all.indices.contains(idx) else { return }
        Settings.touchBarTheme = all[idx]
        dock?.applyThemeFromSettings()
    }

    @objc private func spacingSliderChanged(_ sender: NSSlider) {
        Settings.dockIconSpacing = Int(sender.doubleValue.rounded())
        refreshValueLabels()
        dock?.applyIconSpacingFromSettings()
    }

    @objc private func toggleChanged(_ sender: NSSwitch) {
        let on = sender.state == .on
        switch sender.tag {
        case 1:
            Settings.enabled = on
            dock?.setEnabled(on)
        case 2:
            Settings.showPinned = !on
            dock?.reloadFromSettings()
        case 3:
            Settings.hideFinder = on
            dock?.reloadFromSettings()
        case 4:
            Settings.showTrash = on
            dock?.reloadFromSettings()
        case 5:
            Settings.showControlStrip = on
            dock?.reloadLayout()
        case 10:
            Settings.showClockWidget = on
            dock?.reloadWidgets()
        case 11:
            Settings.showSystemMonitorWidget = on
            dock?.reloadWidgets()
        case 12:
            Settings.showNowPlaying = on
            dock?.reloadWidgets()
        case 13:
            Settings.showQuickActionsWidget = on
            dock?.reloadWidgets()
        case 14:
            Settings.showSystemControlsWidget = on
            dock?.reloadWidgets()
        case 20:
            Settings.clockUse24Hour = on
            dock?.reloadWidgets()
        case 21:
            Settings.clockShowSeconds = on
            dock?.reloadWidgets()
        case 22:
            Settings.clockShowDate = on
            dock?.reloadWidgets()
        case 30:
            Settings.sysmonShowCPU = on
            dock?.reloadWidgets()
        case 31:
            Settings.sysmonShowMemory = on
            dock?.reloadWidgets()
        case 32:
            Settings.sysmonShowNetwork = on
            dock?.reloadWidgets()
        case 33:
            Settings.sysmonShowBattery = on
            dock?.reloadWidgets()
        case 40:
            Settings.nowPlayingShowTrackButtons = on
            dock?.reloadWidgets()
        case 50:
            Settings.quickActionsShowLabels = on
            dock?.reloadWidgets()
        default:
            break
        }
        reloadFromSettings()
    }

    // MARK: - 快捷操作 CRUD

    private func reloadQuickActionsTable() {
        quickActions = Settings.quickActions
        actionsTable.reloadData()
        if actionsTable.numberOfRows > 0, actionsTable.selectedRow < 0 {
            actionsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    private func persistQuickActionsAndReload(selecting row: Int? = nil) {
        Settings.quickActions = quickActions
        actionsTable.reloadData()
        if let row, row >= 0, row < quickActions.count {
            actionsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        dock?.reloadWidgets()
    }

    @objc private func addQuickAction() {
        presentQuickActionEditor(existing: nil) { [weak self] newItem in
            guard let self else { return }
            self.quickActions.append(newItem)
            self.persistQuickActionsAndReload(selecting: self.quickActions.count - 1)
        }
    }

    @objc private func editQuickAction() {
        let row = actionsTable.selectedRow
        guard row >= 0, row < quickActions.count else { return }
        let existing = quickActions[row]
        presentQuickActionEditor(existing: existing) { [weak self] updated in
            guard let self, row < self.quickActions.count else { return }
            self.quickActions[row] = updated
            self.persistQuickActionsAndReload(selecting: row)
        }
    }

    @objc private func testQuickAction() {
        let row = actionsTable.selectedRow
        guard row >= 0, row < quickActions.count else { return }
        QuickActionRunner.run(quickActions[row])
    }

    @objc private func deleteQuickAction() {
        let row = actionsTable.selectedRow
        guard row >= 0, row < quickActions.count else { return }
        quickActions.remove(at: row)
        persistQuickActionsAndReload(selecting: min(row, quickActions.count - 1))
    }

    @objc private func moveQuickActionUp() {
        let row = actionsTable.selectedRow
        guard row > 0, row < quickActions.count else { return }
        quickActions.swapAt(row, row - 1)
        persistQuickActionsAndReload(selecting: row - 1)
    }

    @objc private func moveQuickActionDown() {
        let row = actionsTable.selectedRow
        guard row >= 0, row < quickActions.count - 1 else { return }
        quickActions.swapAt(row, row + 1)
        persistQuickActionsAndReload(selecting: row + 1)
    }

    @objc private func resetQuickActions() {
        quickActions = QuickActionItem.defaultActions
        persistQuickActionsAndReload(selecting: 0)
    }

    private func presentQuickActionEditor(existing: QuickActionItem?, onSave: @escaping (QuickActionItem) -> Void) {
        let editor = QuickActionEditorModal(existing: existing)
        if let result = editor.run(parent: window) {
            onSave(result)
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        quickActions.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < quickActions.count else { return nil }
        let item = quickActions[row]
        let id = NSUserInterfaceItemIdentifier("quickActionCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let view = NSTableCellView()
            view.identifier = id
            return view
        }()
        cell.subviews.forEach { $0.removeFromSuperview() }

        let iconImg = tintedSymbol(named: item.symbolName, pointSize: 13, color: accent)
            ?? tintedSymbol(named: "bolt.fill", pointSize: 13, color: accent)
        let iconView = NSImageView(image: iconImg ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleField = NSTextField(labelWithString: item.title)
        titleField.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.translatesAutoresizingMaskIntoConstraints = false

        let subField = NSTextField(labelWithString: item.subtitle)
        subField.font = .systemFont(ofSize: 10.5)
        subField.textColor = .secondaryLabelColor
        subField.lineBreakMode = .byTruncatingMiddle
        subField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(iconView)
        cell.addSubview(titleField)
        cell.addSubview(subField)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),

            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            titleField.widthAnchor.constraint(lessThanOrEqualToConstant: 90),

            subField.leadingAnchor.constraint(equalTo: titleField.trailingAnchor, constant: 10),
            subField.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            subField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        cell.textField = titleField
        return cell
    }

    // MARK: - 权限与退出

    @objc private func checkPermissions() {
        AppSwitcher.promptAccessibilityIfNeeded()
        let status = AppSwitcher.permissionStatus()
        DebugLog.write("permissions ax=\(status.ax) automation=\(status.automation) detail=\(status.detail)")

        let sky = SkyLightBridge.isAvailable
        let alert = NSAlert()
        alert.messageText = "权限状态"
        alert.informativeText = """
        自动化(System Events): \(status.automation ? "已开启" : "未开启")
        跨桌面接口(SkyLight): \(sky ? "可用" : "不可用")
        辅助功能: \(status.ax ? "已开启" : "未开启") ← 恢复最小化窗口必需

        未开启时请到 系统设置 → 隐私与安全性 勾选 DockBar。
        """
        alert.alertStyle = status.automation && sky && status.ax ? .informational : .warning
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "打开隐私设置")
        if let window {
            alert.beginSheetModal(for: window) { resp in
                if resp == .alertSecondButtonReturn {
                    self.openPrivacySettings()
                }
            }
        } else {
            let resp = alert.runModal()
            if resp == .alertSecondButtonReturn {
                self.openPrivacySettings()
            }
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - 快捷操作编辑弹窗

private final class QuickActionEditorModal: NSObject {
    private let existingID: String
    private let typePopup = NSPopUpButton()
    private let builtinPopup = NSPopUpButton()
    private let titleField = NSTextField()
    private let symbolField = NSTextField()
    private let payloadField = NSTextField()
    private let payloadLabel = NSTextField(labelWithString: "执行内容")

    init(existing: QuickActionItem?) {
        self.existingID = existing?.id ?? UUID().uuidString
        super.init()

        for t in QuickActionItem.ActionType.allCases {
            typePopup.addItem(withTitle: t.displayName)
        }
        for b in QuickActionItem.BuiltinAction.allCases {
            builtinPopup.addItem(withTitle: b.displayName)
        }

        if let existing {
            if let ti = QuickActionItem.ActionType.allCases.firstIndex(of: existing.type) {
                typePopup.selectItem(at: ti)
            }
            if existing.type == .builtin,
               let b = QuickActionItem.BuiltinAction(rawValue: existing.payload),
               let bi = QuickActionItem.BuiltinAction.allCases.firstIndex(of: b) {
                builtinPopup.selectItem(at: bi)
            }
            titleField.stringValue = existing.title
            symbolField.stringValue = existing.symbolName
            payloadField.stringValue = existing.payload
        } else {
            let first = QuickActionItem.BuiltinAction.screenshotArea
            titleField.stringValue = first.defaultTitle
            symbolField.stringValue = first.defaultSymbol
            payloadField.stringValue = first.rawValue
        }

        typePopup.target = self
        typePopup.action = #selector(typeChanged)
        builtinPopup.target = self
        builtinPopup.action = #selector(builtinChanged)
    }

    func run(parent: NSWindow?) -> QuickActionItem? {
        let alert = NSAlert()
        alert.messageText = "编辑快捷操作"
        alert.informativeText = "可绑定系统内置功能、Shell 脚本、AppleScript、网址或应用。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 175))

        func addRow(y: CGFloat, label: String, control: NSView) {
            let lbl = NSTextField(labelWithString: label)
            lbl.frame = NSRect(x: 0, y: y + 3, width: 78, height: 18)
            lbl.font = .systemFont(ofSize: 12)
            container.addSubview(lbl)
            control.frame = NSRect(x: 84, y: y, width: 292, height: 24)
            container.addSubview(control)
        }

        addRow(y: 146, label: "操作类型", control: typePopup)
        addRow(y: 112, label: "按钮名称", control: titleField)
        addRow(y: 78, label: "SF 图标", control: symbolField)

        payloadLabel.frame = NSRect(x: 0, y: 47, width: 78, height: 18)
        payloadLabel.font = .systemFont(ofSize: 12)
        container.addSubview(payloadLabel)

        builtinPopup.frame = NSRect(x: 84, y: 44, width: 292, height: 24)
        payloadField.frame = NSRect(x: 84, y: 44, width: 292, height: 24)
        container.addSubview(builtinPopup)
        container.addSubview(payloadField)

        let symbolTip = NSTextField(labelWithString: "常用 SF 图标：terminal / globe / camera.viewfinder / lock.fill / sparkles / folder")
        symbolTip.font = .systemFont(ofSize: 10)
        symbolTip.textColor = .secondaryLabelColor
        symbolTip.frame = NSRect(x: 0, y: 8, width: 376, height: 28)
        symbolTip.maximumNumberOfLines = 2
        container.addSubview(symbolTip)

        syncFieldsVisibility()
        alert.accessoryView = container

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }

        let types = QuickActionItem.ActionType.allCases
        let selectedType = types[max(0, min(typePopup.indexOfSelectedItem, types.count - 1))]
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbol = symbolField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: String
        if selectedType == .builtin {
            let builtins = QuickActionItem.BuiltinAction.allCases
            let b = builtins[max(0, min(builtinPopup.indexOfSelectedItem, builtins.count - 1))]
            payload = b.rawValue
        } else {
            payload = payloadField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !payload.isEmpty else { return nil }
        return QuickActionItem(
            id: existingID,
            title: title.isEmpty ? "快捷" : title,
            symbolName: symbol.isEmpty ? "bolt.fill" : symbol,
            type: selectedType,
            payload: payload
        )
    }

    @objc private func typeChanged() {
        syncFieldsVisibility()
    }

    @objc private func builtinChanged() {
        let builtins = QuickActionItem.BuiltinAction.allCases
        let idx = builtinPopup.indexOfSelectedItem
        guard builtins.indices.contains(idx) else { return }
        let b = builtins[idx]
        titleField.stringValue = b.defaultTitle
        symbolField.stringValue = b.defaultSymbol
        payloadField.stringValue = b.rawValue
    }

    private func syncFieldsVisibility() {
        let types = QuickActionItem.ActionType.allCases
        let idx = max(0, min(typePopup.indexOfSelectedItem, types.count - 1))
        let type = types[idx]
        let isBuiltin = type == .builtin
        builtinPopup.isHidden = !isBuiltin
        payloadField.isHidden = isBuiltin

        switch type {
        case .builtin:
            payloadLabel.stringValue = "内置功能"
        case .shell:
            payloadLabel.stringValue = "Shell 命令"
            payloadField.placeholderString = "例如：open -a Terminal ~/Projects"
        case .appleScript:
            payloadLabel.stringValue = "脚本内容"
            payloadField.placeholderString = "例如：beep 1"
        case .openURL:
            payloadLabel.stringValue = "目标网址"
            payloadField.placeholderString = "例如：https://github.com"
        case .openApp:
            payloadLabel.stringValue = "应用名称"
            payloadField.placeholderString = "例如：Safari 或 /Applications/Visual Studio Code.app"
        }
    }
}

// MARK: - 通用多组件布局拖拽画布

/// 可视化 Touch Bar 分区（所见即所得拖拽画布）：
/// [ 左侧组件色块 ] [ Dock（顶满） ] [ 右侧组件色块 ] ‹ 控制条
/// - 拖动任意色块本体：调整顺序，或跨过 Dock 中线切换左右侧
/// - 拖动任意色块朝向 Dock 的边缘手柄：实时修改该组件宽度
private final class TouchBarLayoutStripView: NSView {
    var onWidgetWidthChanged: ((String, CGFloat) -> Void)?
    var onWidgetWidthCommitted: ((String, CGFloat) -> Void)?
    var onLayoutCommitted: (() -> Void)?

    private let handleHitPadding: CGFloat = 6

    private enum DragMode {
        case none
        case resize(key: String, side: String, startX: CGFloat, initialWidth: CGFloat)
        case chip(key: String, cursorX: CGFloat)
    }

    private var dragMode: DragMode = .none
    private var dropPreview: (side: String, index: Int)?

    override var isFlipped: Bool { true }

    private var contentWidth: CGFloat { CGFloat(Settings.touchBarContentWidth) }
    private var scale: CGFloat { bounds.width / max(contentWidth, 1) }

    private struct Chip {
        let key: String
        let name: String
        let width: CGFloat
        let color: NSColor
    }

    private var chips: [Chip] {
        var list: [Chip] = []
        if Settings.showClockWidget {
            list.append(Chip(key: "clock", name: "时钟", width: CGFloat(Settings.clockWidgetWidth), color: .systemTeal))
        }
        if Settings.showSystemMonitorWidget {
            list.append(Chip(key: "sysmon", name: "监控", width: CGFloat(Settings.systemMonitorWidgetWidth), color: .systemOrange))
        }
        if Settings.showNowPlaying {
            list.append(Chip(key: "nowplaying", name: "音乐", width: CGFloat(Settings.nowPlayingWidgetWidth), color: .systemPurple))
        }
        if Settings.showQuickActionsWidget {
            list.append(Chip(key: "actions", name: "快捷", width: CGFloat(Settings.quickActionsWidgetWidth), color: .systemGreen))
        }
        if Settings.showSystemControlsWidget {
            list.append(Chip(key: "controls", name: "控制", width: CGFloat(Settings.systemControlsWidgetWidth), color: .systemBlue))
        }
        return Settings.orderedWidgetKeys(list.map(\.key)).compactMap { key in list.first { $0.key == key } }
    }

    private struct ChipRect {
        let chip: Chip
        let rect: NSRect
        let side: String
        let handleRect: NSRect
    }

    private func geometry() -> (chips: [ChipRect], dockRect: NSRect, chipScale: CGFloat) {
        let inner = bounds.insetBy(dx: 1, dy: 4)
        let height = inner.height

        var visible = chips
        if case let .chip(key, _) = dragMode {
            visible = visible.filter { $0.key != key }
        }

        let totalPt = visible.reduce(CGFloat(0)) { $0 + $1.width }
        let availablePt = contentWidth - CGFloat(Settings.dockMinWidth)
        let chipScale = totalPt > availablePt ? availablePt / max(totalPt, 1) : 1

        var leftChips: [Chip] = []
        var rightChips: [Chip] = []
        for chip in visible {
            if Settings.widgetSide(for: chip.key) == "right" {
                rightChips.append(chip)
            } else {
                leftChips.append(chip)
            }
        }

        var leftRects: [ChipRect] = []
        var x = inner.minX
        for chip in leftChips {
            let w = chip.width * scale * chipScale
            let rect = NSRect(x: x, y: inner.minY, width: w, height: height)
            let handle = NSRect(x: rect.maxX - 3, y: inner.minY + 4, width: 4, height: height - 8)
            leftRects.append(ChipRect(chip: chip, rect: rect, side: "left", handleRect: handle))
            x += w
        }
        let leftEnd = x

        var rightRects: [ChipRect] = []
        var rightEdge = inner.maxX
        for chip in rightChips.reversed() {
            let w = chip.width * scale * chipScale
            let rect = NSRect(x: rightEdge - w, y: inner.minY, width: w, height: height)
            let handle = NSRect(x: rect.minX - 1, y: inner.minY + 4, width: 4, height: height - 8)
            rightRects.insert(ChipRect(chip: chip, rect: rect, side: "right", handleRect: handle), at: 0)
            rightEdge = rect.minX
        }

        let dockRect = NSRect(x: leftEnd, y: inner.minY, width: max(0, rightEdge - leftEnd), height: height)
        return (leftRects + rightRects, dockRect, chipScale)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inner = bounds.insetBy(dx: 1, dy: 4)
        let (chipRects, dockRect, _) = geometry()

        NSColor.systemGray.withAlphaComponent(0.18).setFill()
        dockRect.fill()

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.85)
        ]
        let smallAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.8)
        ]

        if dockRect.width > 56 {
            let text = "Dock（顶满）" as NSString
            let sz = text.size(withAttributes: labelAttrs)
            text.draw(at: NSPoint(x: dockRect.midX - sz.width / 2, y: dockRect.midY - sz.height / 2), withAttributes: labelAttrs)
        }
        if Settings.showControlStrip {
            ("‹ 控制条" as NSString).draw(at: NSPoint(x: inner.maxX - 44, y: inner.maxY - 11), withAttributes: smallAttrs)
        }

        for item in chipRects {
            drawChip(item.chip, in: item.rect, dimmed: false)
            // 边缘调宽指示条
            NSColor.white.withAlphaComponent(0.60).setFill()
            NSBezierPath(roundedRect: item.handleRect, xRadius: 1.5, yRadius: 1.5).fill()
        }

        if case let .chip(key, cursorX) = dragMode,
           let dragged = chips.first(where: { $0.key == key }) {
            let ghostWidth = dragged.width * scale
            let ghostRect = NSRect(x: cursorX - ghostWidth / 2, y: inner.minY + 2, width: ghostWidth, height: inner.height - 4)
            drawChip(dragged, in: ghostRect, dimmed: false)

            if let preview = dropPreview {
                let x = insertionLineX(preview: preview, geometry: (chipRects, dockRect))
                NSColor.controlAccentColor.withAlphaComponent(0.95).setFill()
                NSRect(x: x - 1.5, y: inner.minY + 2, width: 3, height: inner.height - 4).fill()
            }
        }

        let border = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor.separatorColor.setStroke()
        border.lineWidth = 1
        border.stroke()
    }

    private func drawChip(_ chip: Chip, in rect: NSRect, dimmed: Bool) {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 2), xRadius: 5, yRadius: 5)
        chip.color.withAlphaComponent(dimmed ? 0.35 : 0.58).setFill()
        path.fill()
        chip.color.withAlphaComponent(0.92).setStroke()
        path.lineWidth = 1
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(dimmed ? 0.6 : 0.96)
        ]
        let size = (chip.name as NSString).size(withAttributes: attrs)
        if rect.width >= size.width + 6 {
            (chip.name as NSString).draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                withAttributes: attrs
            )
        }
    }

    private func insertionLineX(preview: (side: String, index: Int), geometry: ([ChipRect], NSRect)) -> CGFloat {
        let (chipRects, dockRect) = geometry
        let innerMinX = bounds.insetBy(dx: 1, dy: 4).minX
        let zone = chipRects.filter { $0.side == preview.side }
        if preview.index == 0 {
            return zone.first?.rect.minX ?? (preview.side == "left" ? innerMinX : dockRect.maxX)
        }
        if preview.index >= zone.count {
            return preview.side == "left" ? dockRect.minX : (zone.last?.rect.maxX ?? dockRect.maxX)
        }
        return zone[preview.index].rect.minX
    }

    // MARK: - 鼠标拖拽：边缘调宽 / 本体排序换侧

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let (chipRects, _, _) = geometry()

        // 优先命中任意芯片的边缘调宽手柄
        if let hit = chipRects.first(where: { $0.handleRect.insetBy(dx: -handleHitPadding, dy: -2).contains(point) }) {
            dragMode = .resize(key: hit.chip.key, side: hit.side, startX: point.x, initialWidth: hit.chip.width)
            return
        }

        if let hit = chipRects.first(where: { $0.rect.insetBy(dx: -1, dy: 0).contains(point) }) {
            dragMode = .chip(key: hit.chip.key, cursorX: point.x)
            dropPreview = computeDrop(at: point)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case let .resize(key, side, startX, initialWidth):
            let deltaPx = point.x - startX
            let deltaPt = (side == "right" ? -deltaPx : deltaPx) / max(scale, 0.01)
            let range = Settings.widgetWidthRange(for: key)
            let nextWidth = min(max(initialWidth + deltaPt, CGFloat(range.lowerBound)), CGFloat(range.upperBound))
            onWidgetWidthChanged?(key, nextWidth)
            needsDisplay = true
        case let .chip(key, _):
            dragMode = .chip(key: key, cursorX: point.x)
            dropPreview = computeDrop(at: point)
            needsDisplay = true
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case let .resize(key, side, startX, initialWidth):
            let deltaPx = point.x - startX
            let deltaPt = (side == "right" ? -deltaPx : deltaPx) / max(scale, 0.01)
            let range = Settings.widgetWidthRange(for: key)
            let nextWidth = min(max(initialWidth + deltaPt, CGFloat(range.lowerBound)), CGFloat(range.upperBound))
            dragMode = .none
            onWidgetWidthCommitted?(key, nextWidth)
            needsDisplay = true
        case let .chip(key, _):
            commitChipDrag(key: key, at: point)
            dragMode = .none
            dropPreview = nil
            needsDisplay = true
        case .none:
            break
        }
    }

    private func computeDrop(at point: CGPoint) -> (side: String, index: Int)? {
        guard case .chip = dragMode else { return nil }
        let (chipRects, dockRect, _) = geometry()
        let side: String = point.x < dockRect.midX ? "left" : "right"
        let zone = chipRects.filter { $0.side == side }
        var index = 0
        for chipRect in zone where point.x > chipRect.rect.midX {
            index += 1
        }
        return (side, index)
    }

    private func commitChipDrag(key: String, at point: CGPoint) {
        guard let drop = computeDrop(at: point) else { return }
        var leftKeys = chips.filter { Settings.widgetSide(for: $0.key) != "right" && $0.key != key }.map(\.key)
        var rightKeys = chips.filter { Settings.widgetSide(for: $0.key) == "right" && $0.key != key }.map(\.key)
        if drop.side == "left" {
            leftKeys.insert(key, at: min(drop.index, leftKeys.count))
        } else {
            rightKeys.insert(key, at: min(drop.index, rightKeys.count))
        }
        Settings.saveWidgetOrder(leftKeys + rightKeys)
        Settings.setWidgetSide(drop.side, for: key)
        onLayoutCommitted?()
    }
}
