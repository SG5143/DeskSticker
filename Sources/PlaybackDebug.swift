import Cocoa

enum PlaybackStatus: Equatable {
    case staticImage
    case measuring
    case playing(Int)
    case paused(String)
    case waiting
    case decodingFailed
    case unavailable
}

// 초당 실제로 바뀐 프레임 수 측정
@MainActor
final class FrameMeter {
    private var updates = 0
    private var started: TimeInterval
    private(set) var fps: Int?

    private var lastGIFIndex: Int?

    init(started: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.started = started
    }

    func record() { updates += 1 }

    func recordGIF(_ index: Int) {
        guard lastGIFIndex != index else { return }
        lastGIFIndex = index
        record()
    }

    func reset(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        updates = 0
        started = now
        fps = nil
        lastGIFIndex = nil
    }

    func sample(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let elapsed = now - started
        guard elapsed >= 0.5 else { return }
        fps = Int((Double(updates) / elapsed).rounded())
        started = now
        updates = 0
    }
}

@MainActor
final class PlaybackDebug: NSObject {
    private var timer: Timer?
    private weak var windows: StickerWindows?
    private var metrics = ProcessMetrics()
    private(set) var snapshot = DebugSnapshot()
    private(set) var panel: DebugOverlay?
    private var rowsRevision: UInt64?
    private var ticks = 0
    var enabled: Bool { windows != nil }
    var measuring: Bool { timer != nil }

    isolated deinit { stop() }

    func toggle(_ windows: StickerWindows) {
        if enabled { stop(); return }
        self.windows = windows
        NotificationCenter.default.addObserver(self, selector: #selector(render),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        windows.onEnvironmentPauseChange = { [weak self] in self?.syncMeasurement() }
        syncMeasurement()
    }

    private func syncMeasurement() {
        guard let windows else { return }
        if windows.environmentPaused {
            suspendMeasurement()
            return
        }
        guard !measuring else { return }
        timer = Timer.onMain(every: 1, repeats: true) { [weak self] in
            guard let self else { return }
            ticks += 1
            metrics.sample()
            refresh(sample: true)
        }
        metrics.sample()
        refresh()
    }

    private func suspendMeasurement() {
        timer?.invalidate()
        timer = nil
        windows?.entries.forEach { $0.view?.meter = nil }
        panel?.orderOut(nil)
        metrics = ProcessMetrics()
    }

    private func stop() {
        windows?.onEnvironmentPauseChange = nil
        NotificationCenter.default.removeObserver(self)
        suspendMeasurement()
        windows = nil
        panel = nil
        rowsRevision = nil
        snapshot = DebugSnapshot()
        ticks = 0
    }

    func refresh(sample: Bool = false) {
        guard measuring, let windows else { return }
        if rowsRevision != windows.entriesRevision {
            var counts = [String: Int]()
            snapshot.rows = windows.entries.map { entry in
                let file = URL(fileURLWithPath: entry.record.path, isDirectory: false).lastPathComponent
                let n = counts[file, default: 0] + 1
                counts[file] = n
                return DebugSnapshot.Row(name: n == 1 ? file : "\(file) (\(n))", status: .unavailable)
            }
            rowsRevision = windows.entriesRevision
        }
        snapshot.cpu = metrics.cpu
        snapshot.ram = metrics.ram
        for (index, entry) in windows.entries.enumerated() {
            snapshot.rows[index].status = status(entry.view, sample: sample)
        }
        render()
    }

    private func status(_ view: Sticker?, sample: Bool) -> PlaybackStatus {
        guard let view else { return .unavailable }
        guard view.isAnimated else { return .staticImage }
        if view.meter == nil { view.meter = FrameMeter() }
        if sample { view.meter?.sample() }
        if let reason = view.pauseReason { return .paused(reason) }
        if view.decodingFailed { return .decodingFailed }
        guard let fps = view.meter?.fps else { return .measuring }
        return fps > 0 ? .playing(fps) : .waiting
    }

    @objc private func render() {
        guard measuring else { return }
        // 첫 화면은 키보드 포커스와 무관한 macOS 주 디스플레이
        guard let primary = NSScreen.screens.first else {
            panel?.orderOut(nil)
            return
        }
        if panel == nil { panel = DebugOverlay() }
        panel?.show(snapshot, in: primary.visibleFrame, page: ticks / 5)
    }
}
