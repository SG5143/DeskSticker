import Cocoa
import CryptoKit

extension Baseline {
    // 창을 화면에 올리지 않고 실제 WebP 재생 경로를 사용한다. 시스템 창 가림 검사는 GUI 모드에서 별도로 수행한다.
    @MainActor
    static func stability(_ fixture: URL) async throws {
        let loader = StickerImageLoader()
        var panels = [NSPanel]()
        var views = [Sticker]()
        defer {
            views.forEach { $0.stop() }
            panels.forEach { $0.contentView = nil }
        }
        for _ in 0..<4 {
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 156, height: 78),
                                styleMask: .borderless, backing: .buffered, defer: false)
            let view = Sticker()
            panel.contentView = view
            let item = try await loader.load(fixture)
            view.configure(item.image, path: item.path)
            view.meter = FrameMeter()
            view.setPlaybackPause(nil)
            panels.append(panel)
            views.append(view)
        }
        try await Task.sleep(for: .seconds(2))
        for minute in 1...30 {
            var low = Int.max
            var high = 0
            var samples = 0
            try await interval("minute_\(minute)", seconds: 60) {
                for view in views {
                    guard !view.decodingFailed, view.pauseReason == nil, let meter = view.meter else {
                        throw Failure.unexpectedStickerState
                    }
                    meter.sample()
                    guard let fps = meter.fps else { throw Failure.missingFrame }
                    low = min(low, fps)
                    high = max(high, fps)
                    samples += 1
                }
            }
            print("FPS min=\(low) max=\(high) checks=\(samples)")
            fflush(nil)
        }
    }
}

extension Baseline {
    // 프레임의 실제 색과 알파를 지정된 바이트 순서로 비교한다.
    @MainActor
    static func quality(_ fixture: URL) async throws {
        let loader = StickerImageLoader()
        for size in [156, 312, 624] {
            let item = try await loader.load(fixture, maxPixel: size)
            guard case let .webP(frames, _, _, _) = item.image else { throw Failure.missingFrame }
            var digest = SHA256()
            var delays = [Double]()
            for i in 0..<frames.count {
                let result = try await frame(frames, index: i, limit: size)
                let image = result.pixels
                guard result.index == i, image.width == size, image.height == size / 2,
                      let canvas = CGContext(data: nil, width: image.width, height: image.height,
                        bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                      let data = canvas.data else { throw Failure.missingFrame }
                canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                digest.update(bufferPointer: UnsafeRawBufferPointer(start: data, count: image.height * canvas.bytesPerRow))
                delays.append(result.delay)
            }
            print("pixels=\(size) delays=\(delays) \(digest.finalize())")
        }
        for _ in 0..<5 {
            let reader = AnimationMaskReader()
            for name in ["mask_first", "mask_repeat"] {
                try await timed(name) {
                    guard await reader.read(fixture) != nil else { throw Failure.missingFrame }
                }
            }
        }
    }

    @MainActor
    static func cycles(_ fixture: URL) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskSticker-cycles-\(UUID())")
        let store = StickerStore(root: root)
        try store.save(Layout(records: [], floating: false))
        let manager = StickerManager(store: store)
        defer {
            manager.windows.replace(with: Layout(records: [], floating: false))
            manager.flushSaves()
            try? FileManager.default.removeItem(at: root)
        }
        try await manager.start()
        for i in 1...50 {
            await manager.importFiles([fixture], displayType: .overlay)
            guard let entry = manager.windows.entries.first, let view = entry.view else { throw Failure.missingFrame }
            let initial = view.image
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while view.image === initial || view.pauseReason != nil {
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure.invisibleSticker }
                try await Task.sleep(for: .milliseconds(10))
            }
            try await manager.removeFromList(entry)
            guard manager.windows.entries.isEmpty else { throw Failure.unexpectedStickerState }
            try await Task.sleep(for: .milliseconds(50))
            if i % 5 == 0 {
                print(String(format: "cycles=%d RSS=%.2f MiB", i, Double(try Sample.take().rss) / 1048576))
            }
        }
        try await interval("after_removal")
    }

    @MainActor
    static func resume(_ fixture: URL) async throws {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 156, height: 78),
                            styleMask: .borderless, backing: .buffered, defer: false)
        let view = Sticker()
        panel.contentView = view
        defer { view.stop(); panel.contentView = nil }
        let loaded = try await StickerImageLoader.shared.load(fixture)
        view.configure(loaded.image, path: loaded.path)
        view.setPlaybackPause(nil)
        try await Task.sleep(for: .seconds(2))
        // 재개 시 같은 프레임을 다시 표시하는 첫 갱신은 제외한다.
        for _ in 1...20 {
            view.setPlaybackPause("가려짐")
            let paused = view.image
            try await Task.sleep(for: .milliseconds(150))
            guard view.image === paused else { throw Failure.unexpectedStickerState }
            let start = ProcessInfo.processInfo.systemUptime
            view.setPlaybackPause(nil)
            var previous = paused
            for _ in 0..<2 {
                while view.image === previous {
                    guard ProcessInfo.processInfo.systemUptime - start < 2 else { throw Failure.missingFrame }
                    try await Task.sleep(for: .milliseconds(1))
                }
                previous = view.image
            }
            print(String(format: "resume_ms %.3f", (ProcessInfo.processInfo.systemUptime - start) * 1000))
        }
    }
}

extension Baseline {
    @MainActor
    static func displays(_ fixture: URL) async throws {
        guard let retina = NSScreen.screens.first(where: { $0.backingScaleFactor == 2 }),
              let standard = NSScreen.screens.first(where: { $0.backingScaleFactor == 1 })
        else { throw Failure.missingScreen }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskSticker-displays-\(UUID())")
        let store = StickerStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try store.archive(fixture)
        let initial = CGRect(x: retina.visibleFrame.midX, y: retina.visibleFrame.midY, width: 156, height: 78)
        let record = Record(path: path, rect: initial, locked: false, displayType: .overlay)
        try store.save(Layout(records: [record], floating: false))
        let manager = StickerManager(store: store)
        defer { manager.windows.replace(with: Layout(records: [], floating: false)) }
        try await manager.start()
        guard let view = manager.windows.entries.first?.view, let panel = view.window else {
            throw Failure.missingFrame
        }
        func waitUntil(_ ready: () -> Bool) async throws {
            let start = ProcessInfo.processInfo.systemUptime
            while !ready() {
                guard ProcessInfo.processInfo.systemUptime - start < 3, !view.decodingFailed else {
                    throw Failure.unexpectedStickerState
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        try await waitUntil { view.pauseReason == nil }
        for i in 0..<50 {
            let screen = i.isMultiple(of: 2) ? standard : retina
            let width = 156 + 2 * (i % 5)
            let area = screen.visibleFrame
            let frame = CGRect(x: area.midX, y: area.midY, width: CGFloat(width), height: CGFloat(width) / 2)
            panel.setFrame(frame, display: true)
            view.updateResolution()
            let expected = width * Int(screen.backingScaleFactor)
            try await waitUntil {
                panel.backingScaleFactor == screen.backingScaleFactor &&
                view.image?.representations.first?.pixelsWide == expected && view.pauseReason == nil
            }
        }
        print("display_changes=50 resolution_checks=50")
        for _ in 0..<20 {
            panel.orderOut(nil)
            manager.windows.refreshCoverage()
            try await waitUntil { view.pauseReason != nil }
            let paused = view.image
            try await Task.sleep(for: .milliseconds(150))
            guard view.image === paused else { throw Failure.unexpectedStickerState }
            panel.orderFrontRegardless()
            try await waitUntil { view.pauseReason == nil && view.image !== paused }
        }
        print("hide_resume=20")
    }
}
