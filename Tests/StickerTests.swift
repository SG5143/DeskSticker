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
        var click = LockedClick()
        var opened = 0
        precondition(!click.begin(view))
        precondition(!click.end { _ in opened += 1 })
        view.lock()
        precondition(click.begin(view))
        precondition(click.end { target in
            precondition(target === view)
            opened += 1
        })
        precondition(!click.end { _ in opened += 1 })
        precondition(!click.begin(nil))
        precondition(!click.end { _ in opened += 1 })
        precondition(opened == 1)
        if !AXIsProcessTrusted() { precondition(manager.needsRightClickAccess) }
        precondition(view.box.isHidden && second.panel!.ignoresMouseEvents)
        view.editSize()
        precondition(view.box.isHidden && view.optionsMenu()!.items[2].isEnabled == false)
        precondition(click.begin(view))
        view.lock()
        precondition(click.end { _ in opened += 1 })
        precondition(opened == 1 && !manager.needsRightClickAccess)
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
        let url = URL(fileURLWithPath: "Tests/Fixtures/moving-oval.webp")
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let frames = WebPFrames(source)
        for (index, limit) in [(0, 312), (1, 312), (5, 312), (0, 624), (0, 156)] {
            var result: WebPFrames.Frame?
            frames.request(index, maxPixel: limit) { result = $0 }
            let deadline = Date(timeIntervalSinceNow: 3)
            while result == nil && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            let frame = result!
            precondition(frame.pixels.width == limit && frame.pixels.height == limit / 2)
            precondition(abs(frame.delay - 0.1) < 0.001)
            let rep = NSBitmapImageRep(cgImage: frame.pixels)
            let x = (index * 300 + 125) * limit / 2048
            precondition(rep.colorAt(x: x, y: limit / 4)!.alphaComponent > 0.95)
            precondition(rep.colorAt(x: limit - 1, y: limit / 4)!.alphaComponent < 0.05)
            if index > 0 { precondition(rep.colorAt(x: 10, y: limit / 4)!.alphaComponent < 0.05) }
        }
        let webp = Record(path: url.path, rect: rect, locked: false)
        try windows.insert(webp)
        let panel = windows.entries[0].panel!
        let sticker = windows.entries[0].view!
        for width in [80, 220, 100] {
            panel.setContentSize(NSSize(width: width, height: width / 2))
            sticker.updateResolution()
            let expected = width * Int(panel.backingScaleFactor)
            let deadline = Date(timeIntervalSinceNow: 3)
            while sticker.image?.representations.first?.pixelsWide != expected && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            precondition(sticker.image?.representations.first?.pixelsWide == expected)
        }
        windows.replace(with: Layout(records: [], floating: false))
        print("Sticker tests passed")
    }

}
