import AppKit
import Darwin

/// 系统级「正在播放」数据源（支持 Apple Silicon 与 Intel 双架构）。
/// 1. 优先：vendored 的 ungive/mediaremote-adapter（检查 framework 是否含当前 CPU 架构切片，避免 x86_64 反复崩溃重启）。
/// 2. 自动回退 A：进程内直连 MediaRemote.framework（macOS 13–15.3 在 Intel 上极稳）。
/// 3. 自动回退 B：AppleScript 轮询常见桌面播放器（Apple Music / Spotify），兜底 macOS 15.4+ 未重编 adapter 的场景。
final class NowPlayingStore {
    static let shared = NowPlayingStore()

    struct Track {
        var title = ""
        var artist = ""
        var album = ""
        var playing = false
        var bundleIdentifier = ""
        var supportedCommands: [Int: String] = [:] // id -> name
        var artwork: NSImage?
        /// 进度：elapsedTime 对应 timestamp 时刻的已播放秒数，配合 rate 推算当前进度
        var elapsedTime = 0.0
        var duration = 0.0
        var playbackRate = 1.0
        var timestamp: Date?
    }

    private enum Backend {
        case none
        case adapter
        case fallback
    }

    var onTrackChanged: ((Track?) -> Void)?

    private(set) var track: Track?

    private var backend: Backend = .none
    private var process: Process?
    private var fallbackTimer: Timer?
    private var shouldRun = false
    private var state: [String: Any] = [:]
    private var lastArtworkData: Data?
    /// 进度单调平滑：同一首歌内只进不退，吸收播放器在 play/pause 切换瞬间的异常回退上报
    private var currentSongID: String?
    private var smoothedElapsed = 0.0
    private var lastTrackFingerprint = ""
    private var lineBuffer = Data()
    private var restartWorkItem: DispatchWorkItem?
    private var consecutiveAdapterFailures = 0

    // MARK: - 资源路径与架构探测

    private static func adapterPaths() -> (script: String, framework: String, binary: String)? {
        let script = "mediaremote-adapter.pl"
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("NowPlaying"),
            FileManager.default.currentDirectoryPath.isEmpty
                ? nil
                : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/NowPlaying")
        ]
        for base in candidates.compactMap({ $0 }) {
            let pl = URL(fileURLWithPath: base.path).appendingPathComponent(script).path
            let fw = URL(fileURLWithPath: base.path).appendingPathComponent("MediaRemoteAdapter.framework").path
            let bin = fw + "/MediaRemoteAdapter"
            if FileManager.default.fileExists(atPath: pl),
               FileManager.default.fileExists(atPath: bin) {
                return (pl, fw, bin)
            }
        }
        return nil
    }

    /// 检查 Mach-O / Universal 二进制是否包含当前 CPU 架构切片（x86_64 或 arm64）。
    private static func binarySupportsCurrentArch(at path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4096), header.count >= 8 else { return false }

        #if arch(x86_64)
        let targetCPUType: UInt32 = 0x01000007 // CPU_TYPE_X86_64
        #elseif arch(arm64)
        let targetCPUType: UInt32 = 0x0100000C // CPU_TYPE_ARM64
        #else
        let targetCPUType: UInt32 = 0
        #endif

        func readU32LE(_ offset: Int) -> UInt32 {
            header.withUnsafeBytes { raw in
                raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian
            }
        }
        func readU32BE(_ offset: Int) -> UInt32 {
            header.withUnsafeBytes { raw in
                raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian
            }
        }

        let magicLE = readU32LE(0)
        if magicLE == 0xFEEDFACF { // MH_MAGIC_64
            return readU32LE(4) == targetCPUType
        }

        let magicBE = readU32BE(0)
        if magicBE == 0xCAFEBABE { // FAT_MAGIC (32-bit arch entries, 20 bytes each)
            let count = Int(readU32BE(4))
            for i in 0 ..< min(count, 16) {
                let off = 8 + i * 20
                guard off + 4 <= header.count else { break }
                if readU32BE(off) == targetCPUType { return true }
            }
            return false
        }
        if magicBE == 0xCAFEBABF { // FAT_MAGIC_64 (32 bytes each)
            let count = Int(readU32BE(4))
            for i in 0 ..< min(count, 16) {
                let off = 8 + i * 32
                guard off + 4 <= header.count else { break }
                if readU32BE(off) == targetCPUType { return true }
            }
            return false
        }
        return false
    }

    static var isAdapterCompatible: Bool {
        guard let paths = adapterPaths() else { return false }
        return binarySupportsCurrentArch(at: paths.binary)
    }

    static var isAvailable: Bool { true }

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    // MARK: - 生命周期

    func start() {
        guard !shouldRun else { return }
        shouldRun = true
        consecutiveAdapterFailures = 0

        if Self.isAdapterCompatible {
            backend = .adapter
            spawnStream()
        } else {
            DebugLog.write("nowPlaying.start adapter arch mismatch or missing; using native/AppleScript fallback")
            startFallbackPolling()
        }
    }

    func stop() {
        shouldRun = false
        backend = .none
        restartWorkItem?.cancel()
        restartWorkItem = nil
        process?.terminate()
        process = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        state = [:]
        lastArtworkData = nil
        currentSongID = nil
        smoothedElapsed = 0
        lineBuffer = Data()
        lastTrackFingerprint = ""
        if track != nil {
            track = nil
            onTrackChanged?(nil)
        }
    }

    // MARK: - 播放控制与跳回播放器

    /// 支持 TogglePlayPause / NextTrack / PreviousTrack
    func sendCommand(named name: String) {
        if backend == .adapter, let paths = Self.adapterPaths() {
            let cmdID = track?.supportedCommands.first(where: { $0.value == name })?.key
                ?? Self.defaultMediaRemoteCommandID(for: name)
            if let cmdID {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
                p.arguments = [paths.script, paths.framework, "send", String(cmdID)]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                DispatchQueue.global().async {
                    p.waitUntilExit()
                    if p.terminationStatus != 0 {
                        DebugLog.write("nowPlaying.send \(name) failed: exit=\(p.terminationStatus)")
                    }
                }
                return
            }
        }

        // 回退控制：优先尝试直连 MediaRemote.framework，再兜底 AppleScript
        if let cmdID = Self.defaultMediaRemoteCommandID(for: name),
           DirectMediaRemote.sendCommand(UInt32(cmdID)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.pollFallbackNow()
            }
            return
        }
        sendAppleScriptCommand(named: name)
    }

    /// 长按音乐组件时跳回当前播放器 App
    func openPlayerApp() {
        let bundleID = track?.bundleIdentifier ?? ""
        if !bundleID.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
            return
        }
        // 未获取到 bundleID 时优先尝试激活已运行的音乐类播放器
        let knownPlayers = [
            "com.spotify.client",
            "com.netease.163music",
            "com.tencent.QQMusicMac",
            "com.apple.Music"
        ]
        for bid in knownPlayers {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                running.activate(options: [.activateIgnoringOtherApps])
                return
            }
        }
        if let musicURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: musicURL, configuration: config, completionHandler: nil)
        }
    }

    private static func defaultMediaRemoteCommandID(for name: String) -> Int? {
        switch name {
        case "Play": return 0
        case "Pause": return 1
        case "TogglePlayPause": return 2
        case "Stop": return 3
        case "NextTrack": return 4
        case "PreviousTrack": return 5
        default: return nil
        }
    }

    // MARK: - Adapter Stream 进程

    private func spawnStream() {
        guard shouldRun, backend == .adapter, let paths = Self.adapterPaths() else { return }

        let startedAt = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "stream", "--debounce=200"]

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice

        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.shouldRun, self.backend == .adapter else { return }
                let runtime = Date().timeIntervalSince(startedAt)
                if runtime < 2.0 || proc.terminationStatus != 0 {
                    self.consecutiveAdapterFailures += 1
                } else {
                    self.consecutiveAdapterFailures = 0
                }
                if self.consecutiveAdapterFailures >= 2 {
                    DebugLog.write("nowPlaying.stream failed repeatedly (exit=\(proc.terminationStatus)); switching to fallback")
                    self.process = nil
                    self.startFallbackPolling()
                    return
                }
                DebugLog.write("nowPlaying.stream exited; restart in 3s")
                let item = DispatchWorkItem { [weak self] in
                    self?.spawnStream()
                }
                self.restartWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
            }
        }

        do {
            try p.run()
        } catch {
            DebugLog.write("nowPlaying.stream spawn error: \(error); switching to fallback")
            startFallbackPolling()
            return
        }
        process = p

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                self?.consume(data: data)
            }
        }
        DebugLog.write("nowPlaying.stream spawned pid=\(p.processIdentifier)")
    }

    // MARK: - Intel / 通用原生回退通道（Direct MediaRemote + AppleScript）

    private func startFallbackPolling() {
        guard shouldRun else { return }
        backend = .fallback
        fallbackTimer?.invalidate()
        pollFallbackNow()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.pollFallbackNow()
        }
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }

    private func pollFallbackNow() {
        guard shouldRun, backend == .fallback else { return }
        DirectMediaRemote.fetchNowPlaying { [weak self] directTrack in
            guard let self, self.shouldRun, self.backend == .fallback else { return }
            if let directTrack, !directTrack.title.isEmpty {
                self.applyExternalTrack(directTrack)
                return
            }
            // macOS 15.4+ 进程内 MediaRemote 受限时，回退读取正在运行的 Music / Spotify
            DispatchQueue.global(qos: .utility).async {
                let scriptTrack = Self.queryAppleScriptTrack()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.shouldRun, self.backend == .fallback else { return }
                    self.applyExternalTrack(scriptTrack)
                }
            }
        }
    }

    private func applyExternalTrack(_ next: Track?) {
        guard var next, !next.title.isEmpty else {
            if track != nil {
                track = nil
                onTrackChanged?(nil)
            }
            return
        }
        let songID = "\(next.bundleIdentifier)|\(next.title)|\(next.artist)"
        if songID == currentSongID {
            next.elapsedTime = max(next.elapsedTime, smoothedElapsed)
        } else {
            currentSongID = songID
        }
        smoothedElapsed = max(0, next.elapsedTime)
        next.elapsedTime = smoothedElapsed
        track = next
        onTrackChanged?(next)
    }

    private func sendAppleScriptCommand(named name: String) {
        let targetApp: String
        switch track?.bundleIdentifier {
        case "com.spotify.client":
            targetApp = "Spotify"
        case "com.apple.Music":
            targetApp = "Music"
        default:
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first != nil {
                targetApp = "Spotify"
            } else if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first != nil {
                targetApp = "Music"
            } else {
                return
            }
        }

        let verb: String
        switch name {
        case "TogglePlayPause": verb = "playpause"
        case "NextTrack": verb = "next track"
        case "PreviousTrack": verb = "previous track"
        default: return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "tell application \"\(targetApp)\" to \(verb)"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.pollFallbackNow()
            }
        }
    }

    private static func queryAppleScriptTrack() -> Track? {
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first != nil,
           let track = runPlayerAppleScript(
               bundleID: "com.spotify.client",
               script: """
               tell application "Spotify"
                   if player state is stopped then return ""
                   set st to (player state as string)
                   set t to name of current track
                   set a to artist of current track
                   set d to (duration of current track) / 1000
                   set p to player position
                   return st & "|||" & t & "|||" & a & "|||" & d & "|||" & p
               end tell
               """
           ) {
            return track
        }

        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first != nil,
           let track = runPlayerAppleScript(
               bundleID: "com.apple.Music",
               script: """
               tell application "Music"
                   if player state is stopped then return ""
                   set st to (player state as string)
                   set t to name of current track
                   set a to artist of current track
                   set d to duration of current track
                   set p to player position
                   return st & "|||" & t & "|||" & a & "|||" & d & "|||" & p
               end tell
               """
           ) {
            return track
        }

        return nil
    }

    private static func runPlayerAppleScript(bundleID: String, script: String) -> Track? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return nil
        }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { return nil }
        let parts = out.components(separatedBy: "|||")
        guard parts.count >= 5 else { return nil }
        let stateStr = parts[0].lowercased()
        let title = parts[1]
        guard !title.isEmpty else { return nil }
        let artist = parts[2]
        let duration = Double(parts[3]) ?? 0
        let elapsed = Double(parts[4]) ?? 0
        return Track(
            title: title,
            artist: artist,
            album: "",
            playing: stateStr == "playing",
            bundleIdentifier: bundleID,
            supportedCommands: [2: "TogglePlayPause", 4: "NextTrack", 5: "PreviousTrack"],
            artwork: nil,
            elapsedTime: elapsed,
            duration: duration,
            playbackRate: stateStr == "playing" ? 1.0 : 0.0,
            timestamp: Date()
        )
    }

    // MARK: - JSON 解析（diff 模式：payload 增量合并进 state）

    private func consume(data: Data) {
        lineBuffer.append(data)
        while let range = lineBuffer.range(of: Data([0x0A])) {
            let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<range.lowerBound)
            lineBuffer.removeSubrange(lineBuffer.startIndex..<range.upperBound)
            guard !lineData.isEmpty else { continue }
            consume(line: String(decoding: lineData, as: UTF8.self))
        }
    }

    private func consume(line: String) {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = object["payload"] as? [String: Any]
        else { return }

        let isDiff = (object["diff"] as? Bool) ?? false
        if isDiff {
            for (key, value) in payload {
                if value is NSNull {
                    state.removeValue(forKey: key)
                } else {
                    state[key] = value
                }
            }
        } else {
            state = payload
        }
        rebuildTrack()
    }

    private func rebuildTrack() {
        guard let rawTitle = state["title"] as? String, !rawTitle.isEmpty else {
            if track != nil {
                track = nil
                onTrackChanged?(nil)
            }
            return
        }

        let commands: [Int: String]
        if let list = state["supportedCommands"] as? [[String: Any]] {
            commands = Dictionary(uniqueKeysWithValues: list.compactMap { entry in
                guard let id = entry["id"] as? Int, let name = entry["name"] as? String,
                      (entry["enabled"] as? Bool) ?? false
                else { return nil }
                return (id, name)
            })
        } else {
            commands = track?.supportedCommands ?? [:]
        }

        var artwork: NSImage?
        if let data = artworkData() {
            artwork = NSImage(data: data)
        }

        let playingNow = (state["playing"] as? Bool) ?? track?.playing ?? false
        let timestampDate = (state["timestamp"] as? String).flatMap { Self.iso8601.date(from: $0) }
        let rate = (state["playbackRate"] as? NSNumber)?.doubleValue ?? track?.playbackRate ?? 1.0
        let songID = (state["uniqueIdentifier"] as? String) ?? rawTitle

        var estimate = (state["elapsedTime"] as? NSNumber)?.doubleValue ?? track?.elapsedTime ?? 0
        if playingNow, let timestampDate {
            estimate += Date().timeIntervalSince(timestampDate) * rate
        }
        if songID == currentSongID {
            estimate = max(estimate, smoothedElapsed)
        } else {
            currentSongID = songID
        }
        smoothedElapsed = max(0, estimate)

        let next = Track(
            title: rawTitle,
            artist: state["artist"] as? String ?? "",
            album: state["album"] as? String ?? "",
            playing: playingNow,
            bundleIdentifier: state["bundleIdentifier"] as? String ?? "",
            supportedCommands: commands,
            artwork: artwork,
            elapsedTime: smoothedElapsed,
            duration: (state["duration"] as? NSNumber)?.doubleValue ?? 0,
            playbackRate: rate,
            timestamp: timestampDate
        )
        track = next
        let fingerprint = "\(next.title)|\(next.artist)|\(next.playing)|\(next.artwork != nil)"
        if fingerprint != lastTrackFingerprint {
            lastTrackFingerprint = fingerprint
            DebugLog.write(
                "nowPlaying.track title=\(next.title) artist=\(next.artist) playing=\(next.playing) artwork=\(next.artwork != nil) app=\(next.bundleIdentifier)"
            )
        }
        onTrackChanged?(next)
    }

    private func artworkData() -> Data? {
        guard let encoded = state["artworkData"] as? String, !encoded.isEmpty else {
            return lastArtworkData
        }
        let data = Data(base64Encoded: encoded)
        if let data, data != lastArtworkData {
            lastArtworkData = data
        }
        return lastArtworkData
    }
}

// MARK: - 进程内直连 MediaRemote.framework（Intel / 旧版 macOS 15.3 及以下原生直通）

private enum DirectMediaRemote {
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (NSDictionary?) -> Void) -> Void
    private typealias SendCmdFn = @convention(c) (UInt32, CFDictionary?) -> Bool

    private static let handle = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
        RTLD_LAZY
    )

    private static let getInfoFn: GetInfoFn? = handle
        .flatMap { dlsym($0, "MRMediaRemoteGetNowPlayingInfo") }
        .map { unsafeBitCast($0, to: GetInfoFn.self) }

    private static let sendCmdFn: SendCmdFn? = handle
        .flatMap { dlsym($0, "MRMediaRemoteSendCommand") }
        .map { unsafeBitCast($0, to: SendCmdFn.self) }

    static func sendCommand(_ command: UInt32) -> Bool {
        guard let sendCmdFn else { return false }
        return sendCmdFn(command, nil)
    }

    static func fetchNowPlaying(completion: @escaping (NowPlayingStore.Track?) -> Void) {
        guard let getInfoFn else {
            completion(nil)
            return
        }
        getInfoFn(.main) { rawInfo in
            guard let info = rawInfo as? [String: Any],
                  let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String,
                  !title.isEmpty
            else {
                completion(nil)
                return
            }
            let artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            let album = info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? ""
            let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0
            let duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
            let elapsed = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
            let timestamp = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date
            var artwork: NSImage?
            if let data = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data {
                artwork = NSImage(data: data)
            }
            let track = NowPlayingStore.Track(
                title: title,
                artist: artist,
                album: album,
                playing: rate > 0.01,
                bundleIdentifier: "",
                supportedCommands: [2: "TogglePlayPause", 4: "NextTrack", 5: "PreviousTrack"],
                artwork: artwork,
                elapsedTime: elapsed,
                duration: duration,
                playbackRate: rate > 0 ? rate : 1.0,
                timestamp: timestamp
            )
            completion(track)
        }
    }
}
