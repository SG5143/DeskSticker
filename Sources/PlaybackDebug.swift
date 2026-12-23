import Cocoa

// 초당 실제로 바뀐 프레임 수 측정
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

    func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - started
        guard elapsed >= 0.5 else { return }
        fps = Int((Double(updates) / elapsed).rounded())
        started = now
        updates = 0
    }
}

final class PlaybackDebug {
    private var timer: Timer?
    private var rows: [(StickerEntry, NSMenuItem)] = []
    var enabled: Bool { timer != nil }

    deinit { stop() }

    func toggle() {
        if enabled {
            stop()
            return
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateRows(sample: true)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        for (entry, _) in rows { entry.view?.meter = nil }
        rows.removeAll()
    }

    func attach(to menu: NSMenu, entries: [StickerEntry]) {
        guard enabled else { return }
        rows = entries.map { entry in
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.indentationLevel = 1
            menu.addItem(item)
            if let view = entry.view, view.isAnimated, view.meter == nil {
                view.meter = FrameMeter()
            }
            return (entry, item)
        }
        if rows.isEmpty { menu.addItem(withTitle: "등록된 스티커 없음", action: nil, keyEquivalent: "") }
        updateRows(sample: false)
    }

    private func updateRows(sample: Bool) {
        for (entry, item) in rows {
            guard let view = entry.view else {
                item.title = "⚠️ \(entry.name) : 미확인"
                continue
            }
            guard let meter = view.meter else {
                item.title = "⚪️ \(entry.name) : 일반 이미지"
                continue
            }
            if sample { meter.sample() }
            let state = view.pauseReason.map { "🟡 \(entry.name) : \($0)" } ?? "🟢 \(entry.name) : 재생 중"
            let rate = meter.fps.map { "\($0) FPS" } ?? "측정 중"
            let title = "\(state) \(rate)"
            if item.title != title { item.title = title }
        }
    }
}
