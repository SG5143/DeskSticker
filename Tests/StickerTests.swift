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
        precondition(
            click.end { target in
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
        func pump(_ duration: TimeInterval) {
            let end = Date(timeIntervalSinceNow: duration)
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                NSApp.updateWindows()
            }
        }
        let webp = Record(path: url.path, rect: rect, locked: false)
        windows.floating = true
        try windows.insert(webp)
        let panel = windows.entries[0].panel!
        let sticker = windows.entries[0].view!
        panel.setFrameOrigin(
            NSPoint(x: NSScreen.main!.visibleFrame.midX, y: NSScreen.main!.visibleFrame.midY))
        for width in [80, 220, 100] {
            panel.setContentSize(NSSize(width: width, height: width / 2))
            sticker.updateResolution()
            let expected = width * Int(panel.backingScaleFactor)
            let deadline = Date(timeIntervalSinceNow: 3)
            while sticker.image?.representations.first?.pixelsWide != expected && Date() < deadline {
                pump(0.01)
            }
            precondition(sticker.image?.representations.first?.pixelsWide == expected)
        }
        func waitFor(_ condition: () -> Bool, line: UInt = #line) {
            let deadline = Date(timeIntervalSinceNow: 3)
            while !condition() && Date() < deadline {
                pump(0.02)
            }
            precondition(condition(), "상태 변경 시간 초과", line: line)
        }
        func checkPaused(line: UInt = #line) {
            let last = sticker.image
            pump(0.45)
            precondition(sticker.image === last, "가려진 상태에서 프레임 변경", line: line)
        }
        let statusMenu = StatusMenu(manager: manager)
        precondition(sticker.meter == nil)
        statusMenu.toggleDebug()
        waitFor { (sticker.meter?.fps ?? 0) > 0 }
        let beforeCover = sticker.image
        waitFor { sticker.image !== beforeCover }
        let cover = NSPanel(
            contentRect: panel.frame.insetBy(dx: -20, dy: -20),
            styleMask: .borderless, backing: .buffered, defer: false)
        cover.isOpaque = true
        cover.backgroundColor = .windowBackgroundColor
        cover.hidesOnDeactivate = false
        cover.level = .modalPanel
        cover.orderFrontRegardless()
        waitFor { !panel.occlusionState.contains(.visible) }
        checkPaused()
        waitFor { sticker.meter?.fps == 0 && sticker.pauseReason == "가려짐" }
        precondition(statusMenu.status.menu!.items.contains { $0.title.contains("가려짐") && $0.title.hasSuffix(" 0 FPS") })
        let paused = sticker.image
        cover.setFrameOrigin(NSPoint(x: panel.frame.midX, y: panel.frame.minY))
        waitFor { sticker.image !== paused }
        cover.orderOut(nil)
        let gifURL = root.appendingPathComponent("two-frames.gif")
        let gif = CGImageDestinationCreateWithURL(gifURL as CFURL, "com.compuserve.gif" as CFString, 2, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0...1 {
            CGImageDestinationAddImage(gif, CGImageSourceCreateImageAtIndex(source, index, nil)!, nil)
        }
        precondition(CGImageDestinationFinalize(gif))
        try windows.insert(
            Record(path: gifURL.path, rect: panel.frame.offsetBy(dx: 150, dy: 0), locked: false))
        manager.changed()
        let gifView = windows.entries[1].view!
        waitFor { (gifView.meter?.fps ?? 0) > 0 }
        print("WebP", sticker.meter?.fps ?? -1, "GIF", gifView.meter?.fps ?? -1)
        waitFor { gifView.animates }
        cover.setFrame(windows.entries[1].panel!.frame.insetBy(dx: -10, dy: -10), display: true)
        cover.orderFrontRegardless()
        waitFor { !gifView.animates }
        waitFor { gifView.meter?.fps == 0 }
        let uncovered = sticker.image
        waitFor { sticker.image !== uncovered }
        cover.orderOut(nil)
        waitFor { gifView.animates }
        windows.environmentChanged(Notification(name: NSWorkspace.screensDidSleepNotification))
        windows.environmentChanged(Notification(name: Notification.Name("com.apple.screenIsLocked")))
        windows.environmentChanged(Notification(name: NSWorkspace.screensDidWakeNotification))
        checkPaused()
        precondition(!gifView.animates && sticker.pauseReason == "화면 잠금")
        let asleep = sticker.image
        windows.environmentChanged(Notification(name: Notification.Name("com.apple.screenIsUnlocked")))
        waitFor { sticker.image !== asleep && gifView.animates }
        statusMenu.toggleDebug()
        precondition(sticker.meter == nil && gifView.meter == nil)
        windows.replace(with: Layout(records: [], floating: false))
        windows.replace(with: Layout(records: [missing, image], floating: false))
        manager.changed()
        let choices = statusMenu.status.menu!.items.first { $0.title.hasPrefix("파일 없음") }!.submenu!
        precondition(choices.items.count == 2)
        let target = choices.items.last!.representedObject as! StickerEntry
        let present = windows.entries[1]
        try manager.removeMissing(present)
        precondition(windows.entries.count == 2)
        try manager.removeMissing(target)
        precondition(windows.entries.count == 1 && windows.entries.first === present)
        let afterRemoval = try store.read(store.current)
        let beforeRemoval = try store.read(store.previous)
        precondition(afterRemoval.records.count == 1 && afterRemoval.records.first?.path == path)
        precondition(beforeRemoval.records.count == 2 && fm.fileExists(atPath: path))
        precondition(!statusMenu.status.menu!.items.contains { $0.title.hasPrefix("파일 없음") })
        windows.replace(with: Layout(records: [], floating: false))
        print("Sticker tests passed")
    }

}
