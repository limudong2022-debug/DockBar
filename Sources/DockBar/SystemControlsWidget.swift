import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Darwin

/// 系统硬件控制引擎：原生零延迟读写内建屏亮度（DisplayServices）与系统音量/静音（CoreAudio HAL）。
enum SystemHardwareController {
    enum ControlKind {
        case brightness
        case volume
    }

    // MARK: - 亮度（DisplayServices.framework，Intel & Apple Silicon 通用）

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let displayServicesHandle = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_LAZY
    )

    private static let getBrightnessFn: GetBrightnessFn? = displayServicesHandle
        .flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetBrightnessFn.self) }

    private static let setBrightnessFn: SetBrightnessFn? = displayServicesHandle
        .flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetBrightnessFn.self) }

    private static func builtinDisplayID() -> CGDirectDisplayID {
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(8, &displays, &count) == .success {
            for i in 0 ..< Int(count) {
                if CGDisplayIsBuiltin(displays[i]) != 0 {
                    return displays[i]
                }
            }
        }
        return CGMainDisplayID()
    }

    static func getBrightness() -> Float {
        guard let fn = getBrightnessFn else { return 0.5 }
        var value: Float = 0.5
        _ = fn(builtinDisplayID(), &value)
        return min(1.0, max(0.0, value))
    }

    static func setBrightness(_ value: Float) {
        let clamped = min(1.0, max(0.0, value))
        if let fn = setBrightnessFn {
            _ = fn(builtinDisplayID(), clamped)
        }
    }

    static func stepBrightness(delta: Float) -> Float {
        let next = min(1.0, max(0.0, getBrightness() + delta))
        setBrightness(next)
        return next
    }

    // MARK: - 音量与静音（CoreAudio HAL）

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    static func getVolume() -> Float {
        guard let device = defaultOutputDeviceID() else { return 0.5 }
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)

        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddr),
           AudioObjectGetPropertyData(device, &virtualAddr, 0, nil, &size, &volume) == noErr {
            return min(1.0, max(0.0, volume))
        }

        for ch: UInt32 in [0, 1, 2] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &scalarAddr),
               AudioObjectGetPropertyData(device, &scalarAddr, 0, nil, &size, &volume) == noErr {
                return min(1.0, max(0.0, volume))
            }
        }
        return 0.5
    }

    static func setVolume(_ value: Float) {
        let clamped = min(1.0, max(0.0, value))
        guard let device = defaultOutputDeviceID() else {
            setVolumeViaAppleScript(clamped)
            return
        }
        // 调大音量时自动解除静音
        if clamped > 0.01 && isMuted() {
            setMuted(false)
        }

        var vol: Float32 = clamped
        let size = UInt32(MemoryLayout<Float32>.size)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddr),
           AudioObjectSetPropertyData(device, &virtualAddr, 0, nil, size, &vol) == noErr {
            return
        }

        var wrote = false
        for ch: UInt32 in [0, 1, 2] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &scalarAddr),
               AudioObjectSetPropertyData(device, &scalarAddr, 0, nil, size, &vol) == noErr {
                wrote = true
            }
        }
        if !wrote {
            setVolumeViaAppleScript(clamped)
        }
    }

    static func stepVolume(delta: Float) -> Float {
        let next = min(1.0, max(0.0, getVolume() + delta))
        setVolume(next)
        return next
    }

    static func isMuted() -> Bool {
        guard let device = defaultOutputDeviceID() else { return false }
        for ch: UInt32 in [0, 1] {
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &addr),
               AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return false
    }

    static func setMuted(_ muted: Bool) {
        guard let device = defaultOutputDeviceID() else {
            runAppleScript("set volume output muted \(muted ? "true" : "false")")
            return
        }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var wrote = false
        for ch: UInt32 in [0, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &addr),
               AudioObjectSetPropertyData(device, &addr, 0, nil, size, &val) == noErr {
                wrote = true
            }
        }
        if !wrote {
            runAppleScript("set volume output muted \(muted ? "true" : "false")")
        }
    }

    @discardableResult
    static func toggleMute() -> Bool {
        let next = !isMuted()
        setMuted(next)
        return next
    }

    private static func setVolumeViaAppleScript(_ value: Float) {
        let pct = Int((value * 100).rounded())
        runAppleScript("set volume output volume \(pct)")
    }

    private static func runAppleScript(_ script: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}

// MARK: - Touch Bar 内置系统控制组件（亮度 + 音量 + 静音，替代宽大的原生 Control Strip）

/// 仅占约 96pt 的无框全高系统控制条（亮度 / 音量 / 静音）：
/// - 亮度键：按住左右滑动直接连续调节亮度；短按呼出全宽实时亮度滑块条
/// - 音量键：按住左右滑动直接连续调节音量；短按呼出全宽实时音量滑块条
/// - 静音键：短按一键静音/取消静音，静音态图标变红高亮
final class SystemControlsWidget: NSObject, TouchBarWidget {
    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.controls")
    private let viewport = FixedWidthTouchBarView()
    private let brightnessButton = SlideControlIconButton(kind: .brightness)
    private let volumeButton = SlideControlIconButton(kind: .volume)
    private let muteButton = MuteToggleIconButton()
    private var syncTimer: Timer?

    /// 点击亮度/音量图标时请求主控制器展示全宽滑块条
    var onRequestSlider: ((SystemHardwareController.ControlKind) -> Void)?

    private lazy var touchBarItem: NSCustomTouchBarItem = {
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = viewport
        return item
    }()

    private enum Metrics {
        static let barHeight: CGFloat = 30
    }

    var id: NSTouchBarItem.Identifier { itemID }
    var widgetKey: String { "controls" }
    var isEnabled: Bool { Settings.showSystemControlsWidget }
    var contentView: NSView? { viewport }

    override init() {
        super.init()
        configureViews()
    }

    func start() {
        applyLayout()
        syncIcons()
        startSyncTimer()
    }

    func stop() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    func reload() {
        applyLayout()
        syncIcons()
        startSyncTimer()
    }

    func applyLayout() {
        let width = CGFloat(Settings.effectiveWidgetWidth(for: widgetKey))
        viewport.fixedWidth = width
        viewport.fixedHeight = Metrics.barHeight
        viewport.frame = NSRect(x: 0, y: 0, width: width, height: Metrics.barHeight)
        viewport.invalidateIntrinsicContentSize()
        viewport.wantsLayer = true
        viewport.layer?.backgroundColor = NSColor.clear.cgColor
        viewport.layer?.borderWidth = 0

        let btnW = floor((width - 4) / 3)
        brightnessButton.frame = NSRect(x: 0, y: 0, width: btnW, height: Metrics.barHeight)
        volumeButton.frame = NSRect(x: btnW + 2, y: 0, width: btnW, height: Metrics.barHeight)
        muteButton.frame = NSRect(x: (btnW + 2) * 2, y: 0, width: max(20, width - (btnW + 2) * 2), height: Metrics.barHeight)

        let theme = Settings.touchBarTheme
        brightnessButton.theme = theme
        volumeButton.theme = theme
        muteButton.theme = theme
        syncIcons()
    }

    func makeItem() -> NSTouchBarItem {
        applyLayout()
        return touchBarItem
    }

    private func configureViews() {
        viewport.onLayout = { [weak self] in
            self?.applyLayout()
        }

        brightnessButton.onTap = { [weak self] in
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            self?.onRequestSlider?(.brightness)
        }
        brightnessButton.onSlideFinished = { [weak self] in
            self?.syncIcons()
        }

        volumeButton.onTap = { [weak self] in
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            self?.onRequestSlider?(.volume)
        }
        volumeButton.onSlideFinished = { [weak self] in
            self?.syncIcons()
        }

        muteButton.onTap = { [weak self] in
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            _ = SystemHardwareController.toggleMute()
            self?.syncIcons()
        }

        viewport.addSubview(brightnessButton)
        viewport.addSubview(volumeButton)
        viewport.addSubview(muteButton)
        applyLayout()
    }

    private func startSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
        guard isEnabled else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.syncIcons()
        }
        RunLoop.main.add(t, forMode: .common)
        syncTimer = t
    }

    func syncIcons() {
        let muted = SystemHardwareController.isMuted()
        let vol = SystemHardwareController.getVolume()
        let bri = SystemHardwareController.getBrightness()
        brightnessButton.level = bri
        volumeButton.level = muted ? 0 : vol
        volumeButton.isMutedState = muted
        muteButton.isMutedState = muted
    }
}

// MARK: - 亮度 / 音量滑控图标按钮（短按展开滑块，按住左右滑动实时调节）

private final class SlideControlIconButton: NSView {
    let kind: SystemHardwareController.ControlKind
    var theme: TouchBarTheme = .graphite { didSet { needsDisplay = true } }
    var level: Float = 0.5 { didSet { needsDisplay = true } }
    var isMutedState = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    var onSlideFinished: (() -> Void)?

    private var touchActive = false
    private var startX: CGFloat = 0
    private var startLevel: Float = 0.5
    private var didSlide = false
    private var isPressed = false { didSet { needsDisplay = true } }

    init(kind: SystemHardwareController.ControlKind) {
        self.kind = kind
        super.init(frame: .zero)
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

        let symbolName: String
        let color: NSColor
        switch kind {
        case .brightness:
            symbolName = level < 0.35 ? "sun.min.fill" : "sun.max.fill"
            color = isPressed ? theme.accentColor : NSColor.white
        case .volume:
            if isMutedState || level <= 0.01 {
                symbolName = "speaker.fill"
                color = NSColor.white.withAlphaComponent(0.55)
            } else if level < 0.45 {
                symbolName = "speaker.wave.1.fill"
                color = isPressed ? theme.accentColor : NSColor.white
            } else {
                symbolName = "speaker.wave.2.fill"
                color = isPressed ? theme.accentColor : NSColor.white
            }
        }

        if let icon = tintedSymbol(named: symbolName, pointSize: 15.5, color: color) {
            let sz = icon.size
            icon.draw(
                in: NSRect(
                    x: (bounds.width - sz.width) / 2,
                    y: (bounds.height - sz.height) / 2 + 1.5,
                    width: sz.width,
                    height: sz.height
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
        }

        // 底部超细实时强度条，一目了然当前亮度/音量
        let barW = max(14, bounds.width - 8)
        let barX = (bounds.width - barW) / 2
        let track = NSBezierPath(roundedRect: NSRect(x: barX, y: 1.0, width: barW, height: 2.0), xRadius: 1, yRadius: 1)
        NSColor.white.withAlphaComponent(0.18).setFill()
        track.fill()

        let fillRatio = CGFloat(isMutedState ? 0 : min(1, max(0.05, level)))
        if fillRatio > 0.01 {
            let fill = NSBezierPath(roundedRect: NSRect(x: barX, y: 1.0, width: barW * fillRatio, height: 2.0), xRadius: 1, yRadius: 1)
            (kind == .brightness ? NSColor.systemYellow : theme.accentColor).setFill()
            fill.fill()
        }
    }

    override func touchesBegan(with event: NSEvent) {
        guard let touch = event.touches(for: self).first else { return }
        beginAt(x: touch.location(in: self).x)
    }

    override func touchesMoved(with event: NSEvent) {
        guard touchActive, let touch = event.touches(for: self).first else { return }
        moveTo(x: touch.location(in: self).x)
    }

    override func touchesEnded(with event: NSEvent) {
        endTouch()
    }

    override func touchesCancelled(with event: NSEvent) {
        touchActive = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        beginAt(x: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard touchActive else { return }
        moveTo(x: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        endTouch()
    }

    private func beginAt(x: CGFloat) {
        touchActive = true
        didSlide = false
        isPressed = true
        startX = x
        startLevel = (kind == .brightness) ? SystemHardwareController.getBrightness() : SystemHardwareController.getVolume()
    }

    private func moveTo(x: CGFloat) {
        let dx = x - startX
        if abs(dx) > 6 {
            didSlide = true
        }
        guard didSlide else { return }
        let next = min(1.0, max(0.0, startLevel + Float(dx / 110.0)))
        level = next
        switch kind {
        case .brightness:
            SystemHardwareController.setBrightness(next)
        case .volume:
            isMutedState = false
            SystemHardwareController.setVolume(next)
        }
    }

    private func endTouch() {
        defer {
            touchActive = false
            isPressed = false
        }
        guard touchActive else { return }
        if didSlide {
            onSlideFinished?()
        } else {
            onTap?()
        }
    }
}

// MARK: - 静音开关图标按钮

private final class MuteToggleIconButton: NSView {
    var theme: TouchBarTheme = .graphite { didSet { needsDisplay = true } }
    var isMutedState = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?

    private var touchActive = false
    private var isPressed = false { didSet { needsDisplay = true } }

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
        } else if isMutedState {
            NSColor.systemRed.withAlphaComponent(0.24).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 5, yRadius: 5).fill()
        }

        let symbol = isMutedState ? "speaker.slash.fill" : "speaker.wave.3.fill"
        let color: NSColor = isMutedState ? .systemRed : .white
        if let icon = tintedSymbol(named: symbol, pointSize: 15.5, color: color) {
            let sz = icon.size
            icon.draw(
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

    override func touchesEnded(with event: NSEvent) {
        defer { touchActive = false; isPressed = false }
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
        defer { touchActive = false; isPressed = false }
        guard touchActive else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onTap?()
        }
    }
}

// MARK: - 全宽可拖滑 Touch Bar 进度条（点亮度/音量图标后在 Touch Bar 临时展开）

final class TouchBarControlSliderView: NSView {
    var value: Float = 0.5 { didSet { needsDisplay = true } }
    var fillColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var onValueChanged: ((Float) -> Void)?

    private var dragging = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let padX: CGFloat = 10
        let trackH: CGFloat = 10
        let trackW = max(20, bounds.width - padX * 2)
        let trackY = (bounds.height - trackH) / 2
        let trackRect = NSRect(x: padX, y: trackY, width: trackW, height: trackH)

        NSColor.white.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: trackH / 2, yRadius: trackH / 2).fill()

        let clamped = CGFloat(min(1, max(0, value)))
        let fillW = max(trackH, trackW * clamped)
        let fillRect = NSRect(x: padX, y: trackY, width: min(trackW, fillW), height: trackH)
        fillColor.setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: trackH / 2, yRadius: trackH / 2).fill()

        // 白色滑块手柄
        let thumbD: CGFloat = 18
        let thumbX = padX + trackW * clamped - thumbD / 2
        let thumbY = (bounds.height - thumbD) / 2
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: thumbX, y: thumbY, width: thumbD, height: thumbD)).fill()
    }

    override func touchesBegan(with event: NSEvent) {
        guard let touch = event.touches(for: self).first else { return }
        dragging = true
        updateFrom(x: touch.location(in: self).x)
    }

    override func touchesMoved(with event: NSEvent) {
        guard dragging, let touch = event.touches(for: self).first else { return }
        updateFrom(x: touch.location(in: self).x)
    }

    override func touchesEnded(with event: NSEvent) {
        dragging = false
    }

    override func touchesCancelled(with event: NSEvent) {
        dragging = false
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        updateFrom(x: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        updateFrom(x: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
    }

    private func updateFrom(x: CGFloat) {
        let padX: CGFloat = 10
        let trackW = max(1, bounds.width - padX * 2)
        let next = Float(min(1, max(0, (x - padX) / trackW)))
        value = next
        onValueChanged?(next)
    }
}
