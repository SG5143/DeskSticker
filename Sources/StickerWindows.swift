import Cocoa

// A missing image retains its saved geometry until the user reconnects it.
final class StickerEntry {
    let record: Record
    let panel: NSPanel?
    init(_ record: Record, panel: NSPanel? = nil) {
        self.record = record
        self.panel = panel
    }
    var view: Sticker? { panel?.contentView as? Sticker }
    var name: String { URL(fileURLWithPath: record.path).deletingPathExtension().lastPathComponent }
    var snapshot: Record {
        guard let panel, let view else { return record }
        return Record(path: record.path, rect: panel.frame, locked: view.locked)
    }

    func close() {
        view?.finishEditing()
        view?.stop()
        panel?.delegate = nil
        panel?.orderOut(nil)
    }
}

final class StickerWindows: NSObject, NSWindowDelegate {
    private(set) var entries: [StickerEntry] = []
    var floating = false {
        didSet { for entry in entries { entry.panel?.level = level } }
    }
    weak var owner: StickerManager?
    var layout: Layout { Layout(records: entries.map { $0.snapshot }, floating: floating) }
    private var pendingSave: Timer?

    func windowDidMove(_ notification: Notification) {
        pendingSave?.invalidate()
        pendingSave = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            self?.owner?.save()
        }
    }

    func replace(with layout: Layout) {
        pendingSave?.invalidate()
        entries.forEach { $0.close() }
        entries.removeAll()
        floating = layout.floating
        for record in layout.records {
            entries.append(makeWindow(record) ?? StickerEntry(record))
        }
    }

    func insert(_ record: Record, replacing missing: StickerEntry? = nil) throws {
        guard let entry = makeWindow(record) else { throw CocoaError(.fileReadCorruptFile) }
        if let missing, let i = entries.firstIndex(where: { $0 === missing && $0.panel == nil }) {
            entries[i] = entry
        } else {
            entries.append(entry)
        }
    }

    func remove(_ sticker: Sticker) {
        guard let i = entries.firstIndex(where: { $0.view === sticker }) else { return }
        entries.remove(at: i).close()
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

    var level: NSWindow.Level {
        floating ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    private func makeWindow(_ record: Record) -> StickerEntry? {
        let sticker = Sticker()
        guard sticker.load(record.path) else {
            return nil
        }
        var rect = record.rect
        let longest = max(rect.width, rect.height)
        let factor =
            (longest > 0 ? longest : 156) / max(1, sticker.originalSize.width, sticker.originalSize.height)
        rect.size = CGSize(
            width: max(1, sticker.originalSize.width * factor),
            height: max(1, sticker.originalSize.height * factor))
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) {
            rect.origin = nextOrigin()
        }
        let panel = NSPanel(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.level = level
        panel.delegate = self
        panel.contentView = sticker
        sticker.owner = owner
        sticker.locked = record.locked
        sticker.imageScaling = .scaleProportionallyUpOrDown
        sticker.animates = true
        sticker.box.frame = sticker.bounds
        sticker.box.autoresizingMask = [.width, .height]
        sticker.box.isHidden = true
        sticker.addSubview(sticker.box)

        panel.orderFrontRegardless()
        sticker.updateResolution()
        return StickerEntry(record, panel: panel)
    }

}
