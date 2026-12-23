import Cocoa

@main
struct StickerTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = StickerStore(root: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let file = root.appendingPathComponent("test.png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
        let path = try store.archive(file)
        let rect = CGRect(origin: NSScreen.main!.visibleFrame.origin, size: CGSize(width: 80, height: 80))
        let missing = Record(path: root.appendingPathComponent("missing.png").path, rect: rect, locked: true)
        let image = Record(path: path, rect: rect, locked: false)
        try store.save(Layout(records: [missing, image], floating: false))
        let manager = StickerManager(store: store)
        try manager.start()
        let windows = manager.windows
        let first = windows.entries[0]
        let second = windows.entries[1]
        precondition(first.panel == nil)
        let view = second.view!
        view.editSize()
        precondition(view.box.superview === view && !view.box.isHidden)
        view.lock()
        precondition(view.box.isHidden && second.panel!.ignoresMouseEvents)
        view.editSize()
        precondition(view.box.isHidden && view.optionsMenu()!.items[2].isEnabled == false)
        view.lock()
        precondition(!second.panel!.ignoresMouseEvents)
        try windows.insert(image, replacing: first)
        precondition(windows.entries.count == 2 && windows.entries[1] === second)
        manager.toggleLevel()
        precondition(second.panel!.level == .floating)
        view.removeSticker()
        let saved = try store.read(store.current)
        precondition(saved.floating && saved.records.count == 1 && saved.records[0].path == path)
        let previous = try store.read(store.previous)
        precondition(previous.records.count == 2)
        windows.replace(with: Layout(records: [], floating: false))
        print("Sticker tests passed")
    }
}
