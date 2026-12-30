import AppKit
import Darwin
import IOKit.ps

/// 系统监控指标快照（原生 Mach / getifaddrs / IOKit 采集，无子进程开销，适合 Intel MacBook Pro 长期驻留）。
struct SystemMetricsSnapshot {
    var cpuPercent: Double = 0          // 0...100
    var memoryPercent: Double = 0       // 0...100
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var batteryPercent: Int? = nil
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var timeRemainingMinutes: Int? = nil
}

/// 原生系统指标采样器。
final class SystemMetricsSampler {
    private var prevCPUUser: UInt64 = 0
    private var prevCPUSystem: UInt64 = 0
    private var prevCPUIdle: UInt64 = 0
    private var prevCPUNice: UInt64 = 0
    private var hasPrevCPU = false

    private var prevNetIn: UInt64 = 0
    private var prevNetOut: UInt64 = 0
    private var prevNetTime: TimeInterval = 0
    private var hasPrevNet = false

    func sample() -> SystemMetricsSnapshot {
        var snap = SystemMetricsSnapshot()
        snap.cpuPercent = sampleCPU()
        let mem = sampleMemory()
        snap.memoryPercent = mem.percent
        snap.memoryUsedGB = mem.usedGB
        snap.memoryTotalGB = mem.totalGB
        let net = sampleNetwork()
        snap.downloadBytesPerSec = net.down
        snap.uploadBytesPerSec = net.up
        let bat = sampleBattery()
        snap.batteryPercent = bat.percent
        snap.isCharging = bat.charging
        snap.isPluggedIn = bat.pluggedIn
        snap.timeRemainingMinutes = bat.remaining
        return snap
    }

    private func sampleCPU() -> Double {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else { return 0 }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        let stride = Int(CPU_STATE_MAX)
        for cpu in 0 ..< Int(numCPUs) {
            let base = cpu * stride
            user &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }

        defer {
            prevCPUUser = user
            prevCPUSystem = system
            prevCPUIdle = idle
            prevCPUNice = nice
            hasPrevCPU = true
        }

        guard hasPrevCPU else { return 0 }
        let dUser = user &- prevCPUUser
        let dSys = system &- prevCPUSystem
        let dIdle = idle &- prevCPUIdle
        let dNice = nice &- prevCPUNice
        let total = dUser &+ dSys &+ dIdle &+ dNice
        guard total > 0 else { return 0 }
        return min(100, max(0, Double(dUser &+ dSys &+ dNice) / Double(total) * 100.0))
    }

    private func sampleMemory() -> (percent: Double, usedGB: Double, totalGB: Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        guard totalBytes > 0 else { return (0, 0, 0) }

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0, totalBytes / 1_073_741_824.0) }

        let pageSize = Double(vm_kernel_page_size)
        // 对齐 macOS 活动监视器：Active + Wired + Compressed（剔除可随时回收的 purgeable / file-backed inactive）
        let active = Double(stats.active_count)
        let wired = Double(stats.wire_count)
        let compressed = Double(stats.compressor_page_count)
        let usedBytes = (active + wired + compressed) * pageSize
        let percent = min(100, max(0, usedBytes / totalBytes * 100.0))
        return (percent, usedBytes / 1_073_741_824.0, totalBytes / 1_073_741_824.0)
    }

    private func sampleNetwork() -> (down: Double, up: Double) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = current.pointee.ifa_data {
                let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalIn &+= UInt64(data.ifi_ibytes)
                totalOut &+= UInt64(data.ifi_obytes)
            }
            cursor = current.pointee.ifa_next
        }

        let now = Date().timeIntervalSinceReferenceDate
        defer {
            prevNetIn = totalIn
            prevNetOut = totalOut
            prevNetTime = now
            hasPrevNet = true
        }

        guard hasPrevNet else { return (0, 0) }
        let dt = now - prevNetTime
        guard dt > 0.1 else { return (0, 0) }
        let dIn = totalIn >= prevNetIn ? (totalIn - prevNetIn) : 0
        let dOut = totalOut >= prevNetOut ? (totalOut - prevNetOut) : 0
        return (Double(dIn) / dt, Double(dOut) / dt)
    }

    private func sampleBattery() -> (percent: Int?, charging: Bool, pluggedIn: Bool, remaining: Int?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return (nil, false, false, nil) }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey as String] as? String,
                  type == (kIOPSInternalBatteryType as String)
            else { continue }

            let current = desc[kIOPSCurrentCapacityKey as String] as? Int
            let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int
            let percent: Int?
            if let current, let maxCap, maxCap > 0 {
                percent = min(100, max(0, Int((Double(current) / Double(maxCap) * 100.0).rounded())))
            } else {
                percent = current
            }
            let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let powerState = desc[kIOPSPowerSourceStateKey as String] as? String
            let isPlugged = powerState == (kIOPSACPowerValue as String)
            let remainingRaw = desc[kIOPSTimeToEmptyKey as String] as? Int
            let remaining = (remainingRaw != nil && remainingRaw! > 0) ? remainingRaw : nil
            return (percent, isCharging, isPlugged, remaining)
        }
        return (nil, false, false, nil)
    }
}

// MARK: - Touch Bar 系统监控小部件

/// Touch Bar 系统状态监控小部件（CPU / 内存 / 实时网速 / 电池电量）：
/// - 短按轮换视图模式（全部已启用指标 / CPU+内存详情 / 网速+电量详情）
/// - 长按打开「活动监视器」
final class SystemMonitorWidget: NSObject, TouchBarWidget {
    enum ViewMode: Int, CaseIterable {
        case overview
        case computeDetail
        case powerNetDetail
    }

    private let itemID = NSTouchBarItem.Identifier("com.yanghuanrong.dockbar.widget.sysmon")
    private let viewport = FixedWidthTouchBarView()
    private let monitorView = SystemMonitorCanvasView()
    private let sampler = SystemMetricsSampler()
    private var timer: Timer?
    private var mode: ViewMode = .overview

    private lazy var touchBarItem: NSCustomTouchBarItem = {
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = viewport
        return item
    }()

    private enum Metrics {
        static let barHeight: CGFloat = 30
    }

    var id: NSTouchBarItem.Identifier { itemID }
    var widgetKey: String { "sysmon" }
    var isEnabled: Bool { Settings.showSystemMonitorWidget }
    var contentView: NSView? { viewport }

    override init() {
        super.init()
        configureViews()
    }

    func start() {
        applyLayout()
        syncTimer()
        pollNow()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func reload() {
        mode = .overview
        applyLayout()
        syncTimer()
        pollNow()
    }

    func applyLayout() {
        let width = CGFloat(Settings.effectiveWidgetWidth(for: widgetKey))
        viewport.fixedWidth = width
        viewport.fixedHeight = Metrics.barHeight
        viewport.frame = NSRect(x: 0, y: 0, width: width, height: Metrics.barHeight)
        viewport.invalidateIntrinsicContentSize()
        // 无框铺满 OLED Touch Bar，释放边框与内边距空间给大字号指标
        viewport.wantsLayer = true
        viewport.layer?.backgroundColor = NSColor.clear.cgColor
        viewport.layer?.borderWidth = 0
        monitorView.frame = viewport.bounds
        monitorView.theme = Settings.touchBarTheme
        monitorView.mode = mode
        monitorView.needsDisplay = true
    }

    func makeItem() -> NSTouchBarItem {
        applyLayout()
        return touchBarItem
    }

    private func configureViews() {
        viewport.onLayout = { [weak self] in
            guard let self else { return }
            self.monitorView.frame = self.viewport.bounds
        }
        monitorView.onTap = { [weak self] in
            self?.cycleMode()
        }
        monitorView.onLongPress = { [weak self] in
            self?.openActivityMonitor()
        }
        viewport.addSubview(monitorView)
        applyLayout()
    }

    private func syncTimer() {
        timer?.invalidate()
        timer = nil
        guard isEnabled else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.pollNow()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func pollNow() {
        guard isEnabled else { return }
        let snap = sampler.sample()
        monitorView.snapshot = snap
        monitorView.mode = mode
        monitorView.needsDisplay = true
    }

    private func cycleMode() {
        let all = ViewMode.allCases
        mode = all[(mode.rawValue + 1) % all.count]
        monitorView.mode = mode
        monitorView.needsDisplay = true
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    }
}

// MARK: - 无框全高监控绘制视图

private final class SystemMonitorCanvasView: NSView {
    var snapshot = SystemMetricsSnapshot()
    var theme: TouchBarTheme = .graphite
    var mode: SystemMonitorWidget.ViewMode = .overview
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?

    private var touchActive = false
    private var longPressFired = false
    private var holdTimer: Timer?
    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    private struct MetricCell {
        let label: String
        let value: String
        let ratio: CGFloat?     // 0...1 用于绘制底部进度条
        let color: NSColor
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

        let cells = buildCells()
        guard !cells.isEmpty else { return }

        let padX: CGFloat = 2
        let gap: CGFloat = 4
        let availWidth = max(10, bounds.width - padX * 2 - gap * CGFloat(max(0, cells.count - 1)))
        let cellWidth = availWidth / CGFloat(cells.count)

        for (index, cell) in cells.enumerated() {
            let x = padX + CGFloat(index) * (cellWidth + gap)
            drawCell(cell, in: NSRect(x: x, y: 0, width: cellWidth, height: bounds.height))
            if index < cells.count - 1 {
                let sepX = x + cellWidth + gap / 2
                NSColor.white.withAlphaComponent(0.14).setFill()
                NSRect(x: sepX, y: 5, width: 0.75, height: bounds.height - 10).fill()
            }
        }
    }

    private func buildCells() -> [MetricCell] {
        switch mode {
        case .computeDetail:
            let memUsedStr = String(format: "%.1fG", snapshot.memoryUsedGB)
            return [
                MetricCell(
                    label: "CPU",
                    value: "\(Int(snapshot.cpuPercent.rounded()))%",
                    ratio: CGFloat(snapshot.cpuPercent / 100.0),
                    color: loadColor(for: snapshot.cpuPercent)
                ),
                MetricCell(
                    label: "内存 \(Int(snapshot.memoryPercent.rounded()))%",
                    value: memUsedStr,
                    ratio: CGFloat(snapshot.memoryPercent / 100.0),
                    color: loadColor(for: snapshot.memoryPercent)
                )
            ]
        case .powerNetDetail:
            var list: [MetricCell] = [
                MetricCell(
                    label: "下载",
                    value: "↓\(formatRate(snapshot.downloadBytesPerSec))",
                    ratio: nil,
                    color: theme.accentColor
                ),
                MetricCell(
                    label: "上传",
                    value: "↑\(formatRate(snapshot.uploadBytesPerSec))",
                    ratio: nil,
                    color: NSColor.systemTeal
                )
            ]
            if let pct = snapshot.batteryPercent {
                let prefix = snapshot.isCharging ? "⚡" : ""
                let rem: String
                if let mins = snapshot.timeRemainingMinutes, !snapshot.isCharging {
                    rem = "\(mins / 60)h\(mins % 60)m"
                } else {
                    rem = snapshot.isCharging ? "充电" : "电量"
                }
                list.append(MetricCell(
                    label: rem,
                    value: "\(prefix)\(pct)%",
                    ratio: CGFloat(pct) / 100.0,
                    color: batteryColor(percent: pct, charging: snapshot.isCharging)
                ))
            }
            return list
        case .overview:
            var list: [MetricCell] = []
            if Settings.sysmonShowCPU {
                list.append(MetricCell(
                    label: "CPU",
                    value: "\(Int(snapshot.cpuPercent.rounded()))%",
                    ratio: CGFloat(snapshot.cpuPercent / 100.0),
                    color: loadColor(for: snapshot.cpuPercent)
                ))
            }
            if Settings.sysmonShowMemory {
                list.append(MetricCell(
                    label: "MEM",
                    value: "\(Int(snapshot.memoryPercent.rounded()))%",
                    ratio: CGFloat(snapshot.memoryPercent / 100.0),
                    color: loadColor(for: snapshot.memoryPercent)
                ))
            }
            if Settings.sysmonShowNetwork {
                list.append(MetricCell(
                    label: "NET",
                    value: "↓\(formatRate(snapshot.downloadBytesPerSec))",
                    ratio: nil,
                    color: theme.accentColor
                ))
            }
            if Settings.sysmonShowBattery, let pct = snapshot.batteryPercent {
                let prefix = snapshot.isCharging ? "⚡" : ""
                list.append(MetricCell(
                    label: "BAT",
                    value: "\(prefix)\(pct)%",
                    ratio: CGFloat(pct) / 100.0,
                    color: batteryColor(percent: pct, charging: snapshot.isCharging)
                ))
            }
            if list.isEmpty {
                list.append(MetricCell(
                    label: "CPU",
                    value: "\(Int(snapshot.cpuPercent.rounded()))%",
                    ratio: CGFloat(snapshot.cpuPercent / 100.0),
                    color: loadColor(for: snapshot.cpuPercent)
                ))
            }
            return list
        }
    }

    private func drawCell(_ cell: MetricCell, in rect: NSRect) {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.0, weight: .bold),
            .foregroundColor: cell.color.withAlphaComponent(0.92)
        ]

        // 数值尽量放大到 13.5pt，列宽较紧时自动微缩避免裁切
        var valFontSize: CGFloat = 13.5
        while valFontSize > 10.0 {
            let w = (cell.value as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: valFontSize, weight: .bold)]).width
            if w <= rect.width - 1 { break }
            valFontSize -= 0.5
        }
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: valFontSize, weight: .bold),
            .foregroundColor: NSColor.white
        ]

        let lSize = (cell.label as NSString).size(withAttributes: labelAttrs)
        let vSize = (cell.value as NSString).size(withAttributes: valueAttrs)

        let labelY = rect.maxY - lSize.height + 0.5
        let valueY = (cell.ratio != nil) ? rect.minY + 3.5 : rect.minY + 2.0

        (cell.label as NSString).draw(
            at: NSPoint(x: rect.midX - lSize.width / 2, y: labelY),
            withAttributes: labelAttrs
        )
        (cell.value as NSString).draw(
            at: NSPoint(x: rect.midX - vSize.width / 2, y: valueY),
            withAttributes: valueAttrs
        )

        if let ratio = cell.ratio {
            let barH: CGFloat = 2.5
            let barW = max(14, rect.width - 2)
            let barX = rect.midX - barW / 2
            let barY = rect.minY + 0.5
            let track = NSBezierPath(roundedRect: NSRect(x: barX, y: barY, width: barW, height: barH), xRadius: 1.25, yRadius: 1.25)
            NSColor.white.withAlphaComponent(0.18).setFill()
            track.fill()

            let clamped = min(1, max(0.06, ratio))
            let fill = NSBezierPath(roundedRect: NSRect(x: barX, y: barY, width: barW * clamped, height: barH), xRadius: 1.25, yRadius: 1.25)
            cell.color.setFill()
            fill.fill()
        }
    }

    private func loadColor(for percent: Double) -> NSColor {
        if percent >= 85 { return .systemRed }
        if percent >= 65 { return .systemOrange }
        return theme.accentColor
    }

    private func batteryColor(percent: Int, charging: Bool) -> NSColor {
        if charging { return .systemGreen }
        if percent <= 15 { return .systemRed }
        if percent <= 25 { return .systemOrange }
        return .systemGreen
    }

    private func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1fM", bytesPerSec / 1_048_576.0)
        }
        if bytesPerSec >= 1024 {
            return String(format: "%.0fK", bytesPerSec / 1024.0)
        }
        return "\(Int(bytesPerSec))B"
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
