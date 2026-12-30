import AppKit

/// Touch Bar 音乐组件：
/// - 保留彩虹光墙进度背景 + 封面 + 「歌名 · 歌手」跑马灯
/// - 统一键帽主题边框与底色
/// - 手势升级：短按播放/暂停、左滑下一首、右滑上一首、长按跳回播放器 App
/// - 可选在右侧展示紧凑 ⏮ / ⏭ 切歌按钮
final class NowPlayingWidget: NSObject, TouchBarWidget {
    private let store: NowPlayingStore
    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.nowplaying")

    private let viewport = FixedWidthTouchBarView()
    private let coverView = CoverView()
    private let titleLabel = MarqueeLabel()
    private let gestureCatcher = MusicGestureCatcher()
    private let prevButton = MiniTrackButton(symbolName: "backward.fill")
    private let nextButton = MiniTrackButton(symbolName: "forward.fill")
    private let lightWall = LightWallView()
    private var currentTrack: NowPlayingStore.Track?

    private lazy var touchBarItem: NSCustomTouchBarItem = {
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = viewport
        return item
    }()

    private enum Metrics {
        static let barHeight: CGFloat = 30
        static let coverSize: CGFloat = 20
        static let trackBtnWidth: CGFloat = 17
        static let trackBtnHeight: CGFloat = 22
    }

    var id: NSTouchBarItem.Identifier { itemID }
    var widgetKey: String { "nowplaying" }
    var isEnabled: Bool { Settings.showNowPlaying }
    var contentView: NSView? { viewport }

    init(store: NowPlayingStore = .shared) {
        self.store = store
        super.init()
        configureViews()
    }

    func start() {
        store.onTrackChanged = { [weak self] track in
            self?.update(track: track)
        }
        if isEnabled {
            store.start()
        }
        update(track: store.track)
    }

    func stop() {
        store.stop()
    }

    func reload() {
        if isEnabled {
            store.start()
        } else {
            store.stop()
        }
        applyLayout()
    }

    func applyLayout() {
        rebuild()
    }

    func makeItem() -> NSTouchBarItem {
        rebuild()
        return touchBarItem
    }

    private var widgetWidth: CGFloat { CGFloat(Settings.effectiveWidgetWidth(for: widgetKey)) }

    // MARK: - 视图

    private func configureViews() {
        Settings.touchBarTheme.applyKeycapStyle(to: viewport, isMusic: true)

        viewport.addSubview(lightWall)

        coverView.frame = NSRect(x: 3, y: (Metrics.barHeight - Metrics.coverSize) / 2, width: Metrics.coverSize, height: Metrics.coverSize)
        viewport.addSubview(coverView)

        titleLabel.frame = NSRect(x: 27, y: 7, width: 60, height: 16)
        titleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        titleLabel.textColor = .white
        viewport.addSubview(titleLabel)

        gestureCatcher.onTap = { [weak self] in self?.togglePlayback() }
        gestureCatcher.onSwipeLeft = { [weak self] in self?.nextTrack() }
        gestureCatcher.onSwipeRight = { [weak self] in self?.previousTrack() }
        gestureCatcher.onLongPress = { [weak self] in self?.openPlayerApp() }
        viewport.addSubview(gestureCatcher)

        prevButton.onTap = { [weak self] in self?.previousTrack() }
        nextButton.onTap = { [weak self] in self?.nextTrack() }
        viewport.addSubview(prevButton)
        viewport.addSubview(nextButton)

        viewport.onLayout = { [weak self] in
            self?.layoutSubviews()
        }

        layoutSubviews()
    }

    private func layoutSubviews() {
        let width = widgetWidth
        let height = Metrics.barHeight
        viewport.fixedWidth = width
        viewport.fixedHeight = height
        viewport.frame = NSRect(x: 0, y: 0, width: width, height: height)
        viewport.invalidateIntrinsicContentSize()
        Settings.touchBarTheme.applyKeycapStyle(to: viewport, isMusic: true)

        let coverSize = Metrics.coverSize
        coverView.frame = NSRect(x: 3, y: (height - coverSize) / 2, width: coverSize, height: coverSize)

        let showButtons = Settings.nowPlayingShowTrackButtons && width >= 116
        prevButton.isHidden = !showButtons
        nextButton.isHidden = !showButtons

        let rightInset: CGFloat
        if showButtons {
            let btnY = (height - Metrics.trackBtnHeight) / 2
            nextButton.frame = NSRect(x: width - Metrics.trackBtnWidth - 3, y: btnY, width: Metrics.trackBtnWidth, height: Metrics.trackBtnHeight)
            prevButton.frame = NSRect(x: nextButton.frame.minX - Metrics.trackBtnWidth - 1, y: btnY, width: Metrics.trackBtnWidth, height: Metrics.trackBtnHeight)
            rightInset = width - prevButton.frame.minX + 3
        } else {
            rightInset = 4
        }

        let textX = coverView.frame.maxX + 4
        let textWidth = max(10, width - textX - rightInset)
        titleLabel.frame = NSRect(x: textX, y: 7, width: textWidth, height: 16)
        lightWall.frame = NSRect(x: 0, y: 0, width: width, height: height)

        // 手势层覆盖封面与歌名区，不遮挡右侧可选切歌按钮
        let gestureWidth = showButtons ? max(36, prevButton.frame.minX - 2) : width
        gestureCatcher.frame = NSRect(x: 0, y: 0, width: gestureWidth, height: height)
    }

    // MARK: - 数据更新

    private func update(track: NowPlayingStore.Track?) {
        currentTrack = track
        rebuild()
    }

    private func rebuild() {
        layoutSubviews()
        guard let track = currentTrack, !track.title.isEmpty else {
            titleLabel.text = "未在播放"
            titleLabel.scrollPaused = true
            coverView.artwork = nil
            lightWall.apply(elapsed: 0, duration: 0, rate: 1, timestamp: nil, playing: false)
            setControlsEnabled(false)
            return
        }
        titleLabel.text = track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)"
        titleLabel.scrollPaused = !track.playing
        coverView.artwork = track.artwork
        lightWall.apply(
            elapsed: track.elapsedTime,
            duration: track.duration,
            rate: track.playbackRate,
            timestamp: track.timestamp,
            playing: track.playing
        )
        setControlsEnabled(true)
    }

    private func setControlsEnabled(_ enabled: Bool) {
        gestureCatcher.isEnabled = enabled
        prevButton.isEnabled = enabled
        nextButton.isEnabled = enabled
    }

    private func togglePlayback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        store.sendCommand(named: "TogglePlayPause")
    }

    private func nextTrack() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        store.sendCommand(named: "NextTrack")
    }

    private func previousTrack() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        store.sendCommand(named: "PreviousTrack")
    }

    private func openPlayerApp() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        store.openPlayerApp()
    }
}

// MARK: - 紧凑切歌按钮

private final class MiniTrackButton: NSView {
    var onTap: (() -> Void)?
    var isEnabled = true {
        didSet { needsDisplay = true }
    }

    private let symbolName: String
    private var touchActive = false
    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    init(symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isPressed && isEnabled {
            NSColor.white.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        let alpha: CGFloat = isEnabled ? 0.90 : 0.30
        if let img = tintedSymbol(named: symbolName, pointSize: 9.5, color: NSColor.white.withAlphaComponent(alpha)) {
            let sz = img.size
            img.draw(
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
        guard isEnabled else { return }
        touchActive = true
        isPressed = true
    }

    override func touchesEnded(with event: NSEvent) {
        defer {
            touchActive = false
            isPressed = false
        }
        guard isEnabled, touchActive else { return }
        onTap?()
    }

    override func touchesCancelled(with event: NSEvent) {
        touchActive = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        touchActive = true
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            touchActive = false
            isPressed = false
        }
        guard isEnabled, touchActive else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onTap?()
        }
    }
}

// MARK: - 封面

/// 圆角封面缩略图；无封面时画音符符号。
private final class CoverView: NSView {
    var artwork: NSImage? {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let artwork {
            let ratio = artwork.size.width > 0 ? artwork.size.height / artwork.size.width : 1
            let fit = bounds.insetBy(dx: 0.5, dy: 0.5)
            var drawRect = fit
            if ratio > 1 {
                drawRect.size.width = fit.height / ratio
                drawRect.origin.x += (fit.width - drawRect.width) / 2
            } else if ratio < 1 {
                drawRect.size.height = fit.width * ratio
                drawRect.origin.y += (fit.height - drawRect.height) / 2
            }
            artwork.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            guard let image = tintedSymbol(named: "music.note", pointSize: 10, color: .white) else { return }
            image.draw(
                in: bounds.insetBy(dx: 5, dy: 5),
                from: .zero,
                operation: .sourceOver,
                fraction: 0.45,
                respectFlipped: false,
                hints: [.interpolation: NSImageInterpolation.high.rawValue]
            )
        }
    }
}

// MARK: - SF Symbol 染色工具

/// SF Symbols 正确渲染：SymbolConfiguration 定尺寸 + sourceAtop 染色。
/// 直绘模板图是黑色，Touch Bar 黑底上不可见。
func tintedSymbol(named name: String, pointSize: CGFloat, color: NSColor) -> NSImage? {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
          let configured = base.withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))
    else { return nil }
    return NSImage(size: configured.size, flipped: false) { rect in
        configured.draw(in: rect)
        NSGraphicsContext.current?.compositingOperation = .sourceAtop
        color.setFill()
        rect.fill()
        return true
    }
}

// MARK: - 光墙进度背景（A 方案）

/// 深蓝黑键帽上的竖向光柱墙：光柱高度随机、顶端亮底端渐隐；
/// 进度头部经过时点亮光柱并「留下来」驻留辉光（非前进动画），
/// 头部有一道亮束 + 顶端闪烁粒子。播放中缓慢呼吸，暂停时冻结变暗。
private final class LightWallView: NSView {
    private struct Streak {
        var x: CGFloat
        var heightFrac: CGFloat
        var hue: CGFloat
        var brightness: CGFloat
        var phase: CGFloat
        var sparklePhase: CGFloat
        var sparkleHeight: CGFloat
    }

    private var elapsed = 0.0
    private var duration = 0.0
    private var rate = 1.0
    private var timestamp: Date?
    private var playing = false
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var time: CGFloat = 0
    private var streaks: [Streak] = []

    override var isFlipped: Bool { true }

    func apply(elapsed: Double, duration: Double, rate: Double, timestamp: Date?, playing: Bool) {
        self.elapsed = elapsed
        self.duration = duration
        self.rate = rate > 0 ? rate : 1.0
        self.timestamp = timestamp
        self.playing = playing
        syncTimer()
        needsDisplay = true
    }

    private func syncTimer() {
        // 暂停时降低帧率（10fps），避免空跑 30fps 重绘占满主线程；播放中保持 30fps
        let shouldRun = duration > 0 && window != nil
        let targetInterval: TimeInterval = playing ? (1.0 / 30) : (1.0 / 10)
        if shouldRun {
            if timer == nil || abs(timerInterval - targetInterval) > 0.001 {
                timer?.invalidate()
                timerInterval = targetInterval
                timer = Timer.scheduledTimer(withTimeInterval: targetInterval, repeats: true) { [weak self] _ in
                    self?.tick()
                }
                if let timer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            }
        } else if timer != nil {
            timer?.invalidate()
            timer = nil
            timerInterval = 0
        }
    }

    private func tick() {
        time += CGFloat(timerInterval > 0 ? timerInterval : (1.0 / 30))
        needsDisplay = true
    }

    private func ensureStreaks() {
        guard streaks.isEmpty else { return }
        let count = 88
        for _ in 0..<count {
            streaks.append(Streak(
                x: CGFloat.random(in: 0...1),
                heightFrac: CGFloat.random(in: 0.3...1.0),
                hue: CGFloat.random(in: 0...1),
                brightness: CGFloat.random(in: 0.65...1.0),
                phase: CGFloat.random(in: 0...(2 * .pi)),
                sparklePhase: CGFloat.random(in: 0...(2 * .pi)),
                sparkleHeight: CGFloat.random(in: 0.1...0.35)
            ))
        }
        streaks.sort { $0.x < $1.x }
    }

    private var progress: Double {
        guard duration > 0 else { return 0 }
        var t = elapsed
        if playing, let timestamp {
            t += Date().timeIntervalSince(timestamp) * rate
        }
        return min(max(t / duration, 0), 1)
    }

    override func viewDidMoveToWindow() {
        syncTimer()
    }

    override func draw(_ dirtyRect: NSRect) {
        ensureStreaks()
        let p = progress
        let dim = playing ? 1.0 : 0.5

        for streak in streaks {
            let dist = p - streak.x
            guard dist >= 0 else { continue }
            let nearGlow = CGFloat(exp(-Double(dist) * 7.0))
            let justLit = min(max(dist / 0.015, 0), 1)
            let linger = 0.80 + 0.20 * sin(time * 0.9 + streak.phase)
            let baseAlpha = (0.18 + 0.55 * nearGlow) * (0.65 + 0.35 * justLit) * streak.brightness * linger * dim
            var hue = streak.x + time * 0.02 + streak.hue * 0.12
            hue = hue.truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
            let sat = 0.55 + (1 - nearGlow) * 0.30
            let top = NSColor(hue: hue, saturation: sat, brightness: 1.0, alpha: min(baseAlpha, 0.95))
            let bottom = NSColor(hue: hue, saturation: min(sat + 0.05, 1), brightness: 0.8, alpha: baseAlpha * 0.08)
            let w = 1.1
            let h = bounds.height * streak.heightFrac * (0.80 + 0.20 * nearGlow)
            let rect = NSRect(x: streak.x * bounds.width - w / 2, y: 0, width: w, height: h)
            NSGradient(colors: [top, bottom])?.draw(in: rect, angle: -90)

            if streak.brightness > 0.6 {
                let twinkle = max(0, sin(time * 2.6 + streak.sparklePhase)) * 0.95 * justLit * dim
                if twinkle > 0.1 {
                    let size = 1.0
                    NSColor(hue: hue, saturation: 0.45, brightness: 1.0, alpha: twinkle).setFill()
                    NSBezierPath(ovalIn: NSRect(
                        x: streak.x * bounds.width - size / 2,
                        y: h * streak.sparkleHeight - size / 2,
                        width: size,
                        height: size
                    )).fill()
                }
            }
        }

        if duration > 0 {
            let x = CGFloat(p) * bounds.width
            var headHue = CGFloat(p) + time * 0.02
            headHue = headHue.truncatingRemainder(dividingBy: 1)
            if headHue < 0 { headHue += 1 }
            let bloomPeak: CGFloat = playing ? 1.0 : 0.6
            let layers: [(halfWidth: CGFloat, alpha: CGFloat)] = [
                (1.5, 0.50), (3.5, 0.28), (7, 0.15), (12, 0.06)
            ]
            for layer in layers {
                let rect = NSRect(x: x - layer.halfWidth, y: 0, width: layer.halfWidth * 2, height: bounds.height)
                let path = NSBezierPath(roundedRect: rect, xRadius: layer.halfWidth, yRadius: layer.halfWidth)
                NSGradient(colors: [
                    NSColor(hue: headHue, saturation: 0.22, brightness: 1.0, alpha: layer.alpha * bloomPeak),
                    NSColor(hue: headHue, saturation: 0.40, brightness: 0.9, alpha: layer.alpha * bloomPeak * 0.10)
                ])?.draw(in: path, angle: -90)
            }

            for streak in streaks where abs(p - streak.x) < 0.045 {
                let twinkle = max(0, sin(time * 2.2 + streak.sparklePhase))
                guard twinkle > 0.15 else { continue }
                let glow = CGFloat(exp(-Double(abs(p - streak.x)) * 7.0))
                let size = 0.6 + streak.brightness * 0.5
                NSColor(hue: headHue, saturation: 0.30, brightness: 1.0, alpha: twinkle * (0.45 + 0.5 * glow) * (playing ? 1 : 0.8)).setFill()
                NSBezierPath(ovalIn: NSRect(
                    x: streak.x * bounds.width - size / 2,
                    y: bounds.height * streak.heightFrac * (0.80 + 0.20 * glow) - size / 2,
                    width: size,
                    height: size
                )).fill()
            }
        }
    }
}

// MARK: - 手势捕获层（短按播放/暂停 + 左/右滑切歌 + 长按跳回播放器）

private final class MusicGestureCatcher: NSView {
    var onTap: (() -> Void)?
    var onSwipeLeft: (() -> Void)?
    var onSwipeRight: (() -> Void)?
    var onLongPress: (() -> Void)?
    var isEnabled = true

    private var startX: CGFloat = 0
    private var lastX: CGFloat = 0
    private var touchActive = false
    private var longPressFired = false
    private var holdTimer: Timer?
    private let swipeThreshold: CGFloat = 22
    private let holdDuration: TimeInterval = 0.45

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(with event: NSEvent) {
        guard let touch = event.touches(for: self).first else { return }
        beginGesture(at: touch.location(in: self).x)
    }

    override func touchesMoved(with event: NSEvent) {
        guard touchActive, let touch = event.touches(for: self).first else { return }
        lastX = touch.location(in: self).x
        if abs(lastX - startX) > 10 {
            cancelHoldTimer()
        }
    }

    override func touchesEnded(with event: NSEvent) {
        if let touch = event.touches(for: self).first {
            lastX = touch.location(in: self).x
        }
        endGesture()
    }

    override func touchesCancelled(with event: NSEvent) {
        cancelGesture()
    }

    override func mouseDown(with event: NSEvent) {
        beginGesture(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard touchActive else { return }
        lastX = convert(event.locationInWindow, from: nil).x
        if abs(lastX - startX) > 10 {
            cancelHoldTimer()
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastX = convert(event.locationInWindow, from: nil).x
        endGesture()
    }

    private func beginGesture(at x: CGFloat) {
        touchActive = true
        longPressFired = false
        startX = x
        lastX = x
        cancelHoldTimer()
        let timer = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
            guard let self, self.touchActive else { return }
            self.longPressFired = true
            self.onLongPress?()
        }
        holdTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endGesture() {
        defer {
            touchActive = false
            cancelHoldTimer()
        }
        guard touchActive else { return }
        if longPressFired {
            longPressFired = false
            return
        }
        let dx = lastX - startX
        if isEnabled {
            if dx <= -swipeThreshold {
                onSwipeLeft?()
                return
            }
            if dx >= swipeThreshold {
                onSwipeRight?()
                return
            }
            onTap?()
        } else {
            // 未播放时点击也直接打开播放器方便一键起播
            onLongPress?()
        }
    }

    private func cancelGesture() {
        touchActive = false
        longPressFired = false
        cancelHoldTimer()
    }

    private func cancelHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
    }
}

// MARK: - 跑马灯文本

private final class MarqueeLabel: NSView {
    var text: String = "" {
        didSet { reset() }
    }

    var font: NSFont = .systemFont(ofSize: 9.5, weight: .medium)
    var textColor: NSColor = .white
    var scrollPaused = false {
        didSet { syncTimer() }
    }

    private var gap: CGFloat = 28
    private var offset: CGFloat = 0
    private var timer: Timer?

    private var textWidth: CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private var needsScroll: Bool {
        textWidth > bounds.width + 0.5
    }

    private func reset() {
        offset = 0
        needsDisplay = true
        syncTimer()
    }

    private func syncTimer() {
        let shouldRun = needsScroll && window != nil && !text.isEmpty && !scrollPaused
        if shouldRun, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                self?.tick()
            }
            if let timer {
                RunLoop.main.add(timer, forMode: .common)
            }
        } else if !shouldRun, timer != nil {
            timer?.invalidate()
            timer = nil
        }
    }

    @objc private func tick() {
        guard !scrollPaused else { return }
        let total = textWidth + gap
        offset += 0.55
        if offset >= total { offset = 0 }
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        syncTimer()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        reset()
    }

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        guard !text.isEmpty else { return }

        if !needsScroll {
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(
                at: NSPoint(x: bounds.minX, y: bounds.midY - size.height / 2),
                withAttributes: attrs
            )
            return
        }

        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        let total = textWidth + gap
        let y = bounds.midY - (text as NSString).size(withAttributes: attrs).height / 2
        (text as NSString).draw(at: NSPoint(x: bounds.minX - offset, y: y), withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: bounds.minX - offset + total, y: y), withAttributes: attrs)
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}
