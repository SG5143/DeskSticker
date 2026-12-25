import Cocoa

// 초당 실제로 바뀐 프레임 수 측정
@MainActor
final class FrameMeter {
    private var updates = 0
    private var started = ProcessInfo.processInfo.systemUptime
    private(set) var fps: Int?

    private var lastGIFIndex: Int?

    func record() { updates += 1 }

    func recordGIF(_ index: Int) {
        guard lastGIFIndex != index else { return }
        lastGIFIndex = index
        record()
    }

    func reset() {
        updates = 0
        started = ProcessInfo.processInfo.systemUptime
        fps = nil
        lastGIFIndex = nil
    }

    func sample() {
        let now = ProcessInfo.processInfo.systemUptime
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
    var enabled: Bool { timer != nil }

    isolated deinit { stop() }

    func toggle(_ windows: StickerWindows) {
        if enabled { stop(); return }
        self.windows = windows
        NotificationCenter.default.addObserver(self, selector: #selector(render),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resetCPU),
                name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(resetCPU),
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
        timer = Timer.onMain(every: 1, repeats: true) { [weak self] in
            guard let self else { return }
            ticks += 1
            metrics.sample()
            refresh(sample: true)
        }
        metrics.sample()
        refresh()
    }

    @objc private func resetCPU() { metrics = ProcessMetrics() }

    private func stop() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        windows?.entries.forEach { $0.view?.meter = nil }
        windows = nil
        panel?.orderOut(nil)
        panel = nil
        rowsRevision = nil
        snapshot = DebugSnapshot()
        metrics = ProcessMetrics()
        ticks = 0
    }

    func refresh(sample: Bool = false) {
        guard enabled, let windows else { return }
        if rowsRevision != windows.entriesRevision {
            var counts = [String: Int]()
            snapshot.rows = windows.entries.map { entry in
                let file = URL(fileURLWithPath: entry.record.path, isDirectory: false).lastPathComponent
                let n = counts[file, default: 0] + 1
                counts[file] = n
                return DebugSnapshot.Row(name: n == 1 ? file : "\(file) (\(n))", status: "")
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

    private func status(_ view: Sticker?, sample: Bool) -> String {
        guard let view else { return "미확인" }
        guard view.isAnimated else { return "일반 이미지" }
        if view.meter == nil { view.meter = FrameMeter() }
        if sample { view.meter?.sample() }
        if let reason = view.pauseReason { return "\(reason) 0 FPS" }
        if view.decodingFailed { return "디코딩 실패 0 FPS" }
        guard let fps = view.meter?.fps else { return "측정 중" }
        return fps > 0 ? "재생 중 \(fps) FPS" : "프레임 대기 중 0 FPS"
    }

    @objc private func render() {
        guard enabled else { return }
        // 첫 화면은 키보드 포커스와 무관한 macOS 주 디스플레이
        guard let primary = NSScreen.screens.first else {
            panel?.orderOut(nil)
            return
        }
        if panel == nil { panel = DebugOverlay() }
        panel?.show(snapshot, in: primary.visibleFrame, page: ticks / 5)
    }
}
