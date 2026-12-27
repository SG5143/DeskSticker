import Cocoa

extension DisplayType {
    var windowLevel: NSWindow.Level {
        switch self {
        case .desktop:
            return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .overlay:
            return .floating
        }
    }
}

// 파일이 없어도 스티커 위치와 크기 유지
@MainActor
final class StickerEntry {
    private(set) var record: Record
    // 편집은 현재 창에서만 허용하고 복원한 오버레이는 입력을 통과시킨다
    private(set) var editingOverlay = false
    var passesThrough: Bool { record.displayType == .overlay && !editingOverlay }
    var canEdit: Bool { !record.locked && !passesThrough }
    var routesLockedClick: Bool { record.locked && !passesThrough }
    var unreadable = false
    let panel: NSPanel?
    init(_ record: Record, panel: NSPanel? = nil) {
        self.record = record
        self.panel = panel
        view?.entry = self
        panel?.level = record.displayType.windowLevel
        updateInput()
    }
    var view: Sticker? { panel?.contentView as? Sticker }
    var name: String { URL(fileURLWithPath: record.path).deletingPathExtension().lastPathComponent }
    var snapshot: Record {
        guard let panel else { return record }
        var snapshot = record
        snapshot.rect = panel.frame
        return snapshot
    }

    func setDisplayType(_ type: DisplayType) {
        guard record.displayType != type else { return }
        view?.finishEditing()
        record.displayType = type
        editingOverlay = false
        panel?.level = type.windowLevel
        updateInput()
    }

    func toggleOverlayEditing() {
        guard record.displayType == .overlay else { return }
        editingOverlay.toggle()
        updateInput()
    }

    func toggleLock() {
        record.locked.toggle()
        updateInput()
    }

    private func updateInput() {
        if !canEdit { view?.finishEditing() }
        panel?.ignoresMouseEvents = !canEdit
    }

    func rememberPosition(on displays: [StickerDisplay]) {
        guard let panel, !displays.isEmpty else { return }
        record.rect = panel.frame
        record.preferred = .capture(panel.frame, on: displays)
    }

    func close() {
        view?.finishEditing()
        view?.stop()
        panel?.delegate = nil
        panel?.orderOut(nil)
    }
}

@MainActor
final class StickerWindows: NSObject, NSWindowDelegate {
    private(set) var entriesRevision: UInt64 = 0
    private(set) var entries: [StickerEntry] = [] {
        didSet { entriesRevision &+= 1 }
    }
    private(set) var defaultDisplayType: DisplayType = .desktop

    var nextBulkType: DisplayType {
        let current = entries.first?.record.displayType ?? defaultDisplayType
        return current == .desktop ? .overlay : .desktop
    }

    func toggleLevel() {
        defaultDisplayType = nextBulkType
        for entry in entries { entry.setDisplayType(defaultDisplayType) }
    }

    weak var owner: StickerManager?
    var layout: Layout { Layout(records: entries.map { $0.snapshot }, floating: defaultDisplayType == .overlay) }
    var connectedDisplays: () -> [StickerDisplay] = { StickerDisplay.connected }
    var windowSnapshot = WindowCoverage.snapshot
    // 창 관리 객체가 다른 스레드에서 해제돼도 타이머는 메인에서 정리한다.
    @MainActor private final class WindowTimers {
        var coverage: Timer?
        var drag: Timer?
        var placement: Timer?

        isolated deinit {
            coverage?.invalidate()
            drag?.invalidate()
            placement?.invalidate()
        }
    }
    private let timers = WindowTimers()

    var onEnvironmentPauseChange: (@MainActor () -> Void)?
    var environmentPaused: Bool { !pausedFor.isEmpty }
    private var pausedFor = Set<Notification.Name>()
    private static let lock = Notification.Name("com.apple.screenIsLocked")
    private static let unlock = Notification.Name("com.apple.screenIsUnlocked")

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenLayoutChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            center.addObserver(self, selector: #selector(environmentChanged(_:)), name: name, object: nil)
        }
        for name in [Self.lock, Self.unlock] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(environmentChanged(_:)), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // 화면 잠금과 절전이 모두 풀려야 재생
    @objc func environmentChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.screensDidWakeNotification
            || notification.name == NSWorkspace.didWakeNotification {
            screenLayoutChanged()
        }
        let wasPaused = environmentPaused
        switch notification.name {
        case NSWorkspace.didWakeNotification: pausedFor.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification: pausedFor.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification:
            pausedFor.remove(NSWorkspace.sessionDidResignActiveNotification)
        case Self.unlock: pausedFor.remove(Self.lock)
        case NSWorkspace.activeSpaceDidChangeNotification: break
        default: pausedFor.insert(notification.name)
        }
        for entry in entries {
            if let panel = entry.panel { updatePlayback(panel) }
        }
        if wasPaused != environmentPaused { onEnvironmentPauseChange?() }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if let panel = notification.object as? NSPanel { updatePlayback(panel) }
    }

    private func monitorCoverage() {
        guard entries.contains(where: { $0.view?.isAnimated == true }) else {
            timers.coverage?.invalidate()
            timers.coverage = nil
            return
        }
        guard timers.coverage == nil else { return }
        let timer = Timer.onMain(every: 1, repeats: true) { [weak self] in
            self?.refreshCoverage()
        }
        timer.tolerance = 0.1
        timers.coverage = timer
    }

    func refreshCoverage() {
        guard pausedFor.isEmpty else { return }
        let panels = entries.filter { $0.view?.isAnimated == true }.compactMap { $0.panel }
        guard !panels.isEmpty else { return }
        // macOS가 보인다고 판단한 창만 추가로 확인한다.
        let list = panels.contains { $0.occlusionState.contains(.visible) } ? windowSnapshot() : []
        for panel in panels {
            updatePlayback(panel, windows: list)
        }
    }

    private func updatePlayback(_ panel: NSPanel, windows: [WindowCoverage] = []) {
        guard let sticker = panel.contentView as? Sticker else { return }
        let reason: String?
        if pausedFor.contains(Self.lock) { reason = "화면 잠금" }
        else if pausedFor.contains(NSWorkspace.sessionDidResignActiveNotification) { reason = "세션 비활성" }
        else if !pausedFor.isEmpty { reason = "절전" }
        else if !panel.isOnActiveSpace { reason = "다른 데스크톱" }
        else if !panel.isVisible || !panel.occlusionState.contains(.visible) { reason = "가려짐" }
        else if WindowCoverage.covered(panel.windowNumber, in: windows, mask: { sticker.animationMask() }) { reason = "가려짐" }
        else { reason = nil }
        sticker.setPlaybackPause(reason)
    }

    // 모니터 연결 중 연달아 들어오는 알림은 마지막에 한 번만 처리
    @objc private func screenLayoutChanged() {
        timers.drag?.invalidate()
        timers.placement?.invalidate()
        timers.placement = Timer.onMain(every: 0.4, repeats: false, mode: .default) { [weak self] in
            guard let self else { return }
            self.timers.placement = nil
            self.fitToDisplays(self.connectedDisplays())
        }
    }

    func fitToDisplays(_ displays: [StickerDisplay]) {
        guard !displays.isEmpty else { return }
        let targets = entries.compactMap { entry -> (NSPanel, CGRect, [CGRect])? in
            guard let panel = entry.panel, let preferred = entry.record.preferred else { return nil }
            let target = preferred.target(on: displays, fallback: entry.record.rect)
            return (panel, target.frame, target.areas)
        }
        var occupied = targets.compactMap { _, frame, areas in
            areas.contains { $0.contains(frame) } ? frame : nil
        }
        for (panel, target, areas) in targets {
            let frame = StickerPlacement.adjusted(target, screens: areas, occupied: occupied)
            if frame != panel.frame { panel.setFrame(frame, display: true) }
            if frame != target { occupied.append(panel.frame) }
            (panel.contentView as? Sticker)?.updateResolution()
            updatePlayback(panel)
        }
        if !targets.isEmpty { owner?.save(reason: .automatic) }
    }

    // macOS가 자동으로 옮긴 창은 원래 위치를 바꾸지 않음
    func rememberUserPlacement(_ view: Sticker) {
        guard let entry = entries.first(where: { $0.view === view }) else { return }
        entry.rememberPosition(on: connectedDisplays())
        owner?.save()
    }

    var editingPlacement: Bool {
        timers.drag?.isValid == true || entries.contains { $0.view?.corner != nil }
    }

    func beginUserDrag(_ view: Sticker) {
        guard let start = view.window?.frame else { return }
        timers.drag?.invalidate()
        let timer = Timer.onMain(every: 0.1, repeats: true) { [weak self, weak view] in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self?.timers.drag?.invalidate()
            guard let view, let end = view.window?.frame, end != start else { return }
            self?.rememberUserPlacement(view)
        }
        timers.drag = timer
    }

    func replace(with layout: Layout) {
        timers.drag?.invalidate()
        entries.forEach { $0.close() }
        entries.removeAll()
        monitorCoverage()
        defaultDisplayType = layout.defaultDisplayType
        for record in layout.records {
            entries.append(StickerEntry(record))
        }
    }

    func insert(_ record: Record, image: StickerImage, replacing missing: StickerEntry? = nil) {
        if let missing {
            guard let i = entries.firstIndex(where: { $0 === missing && $0.panel == nil }) else { return }
            let entry = makeWindow(record, image: image)
            entries[i] = entry
        } else {
            let entry = makeWindow(record, image: image)
            entries.append(entry)
        }
        monitorCoverage()
    }

    func remove(_ sticker: Sticker) {
        guard let i = entries.firstIndex(where: { $0.view === sticker }) else { return }
        entries.remove(at: i).close()
        monitorCoverage()
    }

    func removeMissing(_ entry: StickerEntry) {
        guard entry.panel == nil else { return }
        entries.removeAll { $0 === entry }
    }

    func nextOrigin() -> CGPoint {
        let screen =
            NSScreen.screens.first { $0.visibleFrame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let col = max(1, Int((area.width - 52) / 192))
        let row = max(1, Int((area.height - 52) / 192))
        for i in 0..<(col * row) {
            let p = CGPoint(
                x: area.minX + 52 + CGFloat(i % col) * 192, y: area.minY + 52 + CGFloat(i / col) * 192)
            if !entries.contains(where: { $0.snapshot.rect.contains(CGPoint(x: p.x + 78, y: p.y + 78)) }) {
                return p
            }
        }
        return CGPoint(x: area.midX - 78, y: area.midY - 78)
    }

    private func makeWindow(_ record: Record, image: StickerImage) -> StickerEntry {
        let sticker = Sticker()
        sticker.configure(image, path: record.path)
        var rect = record.rect
        let longest = max(rect.width, rect.height)
        let factor =
            (longest > 0 ? longest : 156) / max(1, sticker.originalSize.width, sticker.originalSize.height)
        rect.size = CGSize(
            width: max(1, sticker.originalSize.width * factor),
            height: max(1, sticker.originalSize.height * factor))
        let displays = connectedDisplays()
        var saved = record
        saved.preferred = record.preferred ?? .capture(rect, on: displays)
        if let target = saved.preferred?.target(on: displays, fallback: rect) {
            rect = StickerPlacement.adjusted(target.frame, screens: target.areas,
                                             occupied: entries.compactMap { $0.panel?.frame })
        }
        saved.rect = rect
        let panel = NSPanel(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.delegate = self
        panel.contentView = sticker
        sticker.owner = owner
        let entry = StickerEntry(saved, panel: panel)
        sticker.imageScaling = .scaleProportionallyUpOrDown
        sticker.box.frame = sticker.bounds
        sticker.box.autoresizingMask = [.width, .height]
        sticker.box.isHidden = true
        sticker.addSubview(sticker.box)

        sticker.updateResolution()
        panel.orderFrontRegardless()
        updatePlayback(panel)
        return entry
    }

}
