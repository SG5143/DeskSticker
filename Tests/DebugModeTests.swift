import Cocoa
import Testing

@testable import DeskSticker

extension WindowTests {
    @Suite("디버그 모드")
    @MainActor struct DebugModeTests {
        @Test("다음 프레임을 읽지 못하면 실패로 표시하고 실제 재생이 재개되면 해제한다")
        func decodingFailure() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let source = try StickerFactory.source()
            let (frames, first) = try WebPFrames.prepare(source, maxPixel: 80) { source, index, options in
                let limit = (options as NSDictionary)[kCGImageSourceThumbnailMaxPixelSize] as? Int ?? 0
                guard index == 0 || limit >= 300 else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, index, options)
            }
            let record = Record(path: try StickerFactory.webP().path, rect: session.rect, locked: false)
            let size = CGSize(width: 2048, height: 1024)
            session.windows.insert(record, image: .webP(frames, size, first, 80))
            let view = try #require(session.windows.entries.first?.view)
            let panel = try #require(view.window)
            try await waitFor("디코딩 중단") { view.decodingFailed }
            let menu = session.menu()
            menu.toggleDebug()
            #expect(menu.debug.snapshot.rows.first?.status == .decodingFailed)
            panel.setContentSize(CGSize(width: 320, height: 160))
            view.updateResolution()
            try await waitFor("재생 표시 복구") {
                guard case .playing(let fps) = menu.debug.snapshot.rows.first?.status else { return false }
                return !view.decodingFailed && fps > 0
            }
        }

        @Test("가려진 WebP는 오버레이에 0 FPS로 표시된다")
        func hiddenFPS() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.webP())
            let menu = session.menu()
            #expect(view.meter == nil)
            menu.toggleDebug()
            try await waitFor("WebP 측정 시작") { (view.meter?.fps ?? 0) > 0 }
            let cover = try session.cover(view)
            defer { cover.orderOut(nil) }
            try await waitFor("WebP 정지") { view.meter?.fps == 0 && view.pauseReason == "가려짐" }
            try await waitFor("가려짐 표시") { menu.debug.snapshot.rows.contains { $0.status == .paused("가려짐") } }
            cover.orderOut(nil)
            try await waitFor("WebP 가림 해제") { view.pauseReason == nil }
            try await checkResumedFPS(view, menu)
            menu.toggleDebug()
            #expect(view.meter == nil)
        }

        @Test("GIF 프레임을 측정하고 모드를 끄면 측정을 중단한다")
        func gifFPS() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.gif(in: session.env.root))
            let menu = session.menu()
            menu.toggleDebug()
            try await waitFor("GIF 측정 시작") { (view.meter?.fps ?? 0) > 0 }
            let cover = try session.cover(view)
            defer { cover.orderOut(nil) }
            try await waitFor("GIF 정지") { view.meter?.fps == 0 && !view.animates }
            view.setPlaybackPause("다른 데스크톱")
            #expect(view.meter?.fps == 0)
            cover.orderOut(nil)
            view.setPlaybackPause(nil)
            try await checkResumedFPS(view, menu)
            menu.toggleDebug()
            #expect(view.meter == nil)
        }

        private func checkResumedFPS(_ view: Sticker, _ menu: StatusMenu) async throws {
            let meter = try #require(view.meter)
            menu.debug.refresh(sample: true)
            #expect(meter.fps == nil)
            #expect(menu.debug.snapshot.rows.first?.status == .measuring)
            try await waitFor("재개 후 FPS 측정") { (meter.fps ?? 0) > 0 }
            view.setPlaybackPause(nil)
            #expect((meter.fps ?? 0) > 0)
        }

        @Test("WebP 스티커 네 개를 동시에 재생한다")
        func fourStickers() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let file = try StickerFactory.webP()
            let views = try (0..<4).map { _ in try session.add(file) }
            session.menu().toggleDebug()
            try await waitFor("모든 스티커 재생") {
                views.allSatisfy { ($0.meter?.fps ?? 0) > 0 }
            }
        }
    }
}

extension WindowTests.DebugModeTests {
    @Test("CPU 기준 시간, 다중 코어, RSS와 조회 실패를 구분한다")
    func metrics() {
        var value = ProcessMetrics()
        value.update(time: 1, total: 2, rss: 10_000_000)
        #expect(value.cpu == "측정 중")
        #expect(value.ram.hasPrefix("10.0 MB / "))
        let capacity: UInt64 = 24 * 1_073_741_824
        #expect(ProcessMetrics.memoryText(rss: 20_000_000, capacity: capacity) == "20.0 MB / 24 GB (0.08%)")
        #expect(ProcessMetrics.memoryText(rss: capacity / 2, capacity: capacity).hasSuffix("(50.00%)"))
        #expect(ProcessMetrics.memoryText(rss: 10_000_000, capacity: 0) == "10.0 MB")
        value.update(time: 3, total: 5, rss: nil)
        #expect(value.cpu == "150.0%")
        #expect(value.ram == "측정 불가")
        value.update(time: 3, total: 6, rss: 1)
        #expect(value.cpu == "측정 불가")
        value.update(time: 4, total: nil, rss: 1)
        #expect(value.cpu == "측정 불가")
        value.update(time: 5, total: 7, rss: 1)
        #expect(value.cpu == "측정 중")
    }

    @Test("주 디스플레이에만 입력을 통과하는 패널을 하나만 표시하고 종료 시 측정을 해제한다")
    func overlay() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let menu = session.menu()
        let debug = menu.debug
        let original = try #require(menu.status.menu)
        let toggle = try #require(original.items.first { $0.action == #selector(StatusMenu.toggleDebug) })
        menu.toggleDebug()
        #expect(menu.status.menu === original)
        #expect(toggle.state == .on)
        #expect(debug.panel?.isVisible == true)
        #expect(debug.snapshot.rows.isEmpty)
        let image = try session.add()
        #expect(debug.snapshot.rows.first?.status == .staticImage)
        session.windows.remove(image)
        session.manager.changed()
        #expect(debug.snapshot.rows.isEmpty)
        let view = try session.add(StickerFactory.webP())
        for _ in 0..<3 {
            if !debug.enabled { menu.toggleDebug() }
            do {
                let screen = try #require(NSScreen.screens.first)
                let panel = try #require(debug.panel)
                debug.refresh()
                #expect(debug.panel === panel)
                #expect(NSApp.windows.filter { $0 is DebugOverlay && $0.isVisible }.count == 1)
                #expect(panel.screen == screen)
                #expect(panel.isVisible && panel.ignoresMouseEvents)
                #expect(!panel.canBecomeKey && panel.level.rawValue > NSWindow.Level.floating.rawValue)
                #expect(panel.frame.minX == screen.visibleFrame.minX + 12)
                #expect(panel.frame.maxY == screen.visibleFrame.maxY - 12)
                let fields = panel.contentView?.subviews.compactMap { $0 as? NSTextField } ?? []
                let texts = fields.map { $0.stringValue }
                #expect(texts.contains("CPU") && texts.contains("GPU"))
                for (key, expected) in [("CPU", DebugHardware.current.cpu), ("GPU", DebugHardware.current.gpu)] {
                    let title = try #require(fields.first { $0.stringValue == key })
                    #expect(fields.contains {
                        $0.frame.minY == title.frame.minY && $0.alignment == .right && $0.stringValue == expected
                    })
                }
                #expect(texts.contains("CPU 사용") && texts.contains("\(debug.snapshot.cpu) (1코어 기준)"))
                #expect(texts.contains { $0.contains(" MB / ") && $0.contains(" GB (") && $0.hasSuffix("%)") })
                #expect(fields.contains { $0.stringValue == "1개" && $0.alignment == .right })
                #expect(!texts.contains("DEBUG"))
                #expect(fields.contains { $0.stringValue.hasPrefix("RAM") })
            }
            #expect(view.meter != nil)
            weak var previousPanel = debug.panel
            menu.toggleDebug()
            #expect(view.meter == nil)
            #expect(debug.panel == nil && !debug.enabled)
            try await waitFor("패널 해제") { previousPanel == nil }
        }
        try await Task.sleep(for: .milliseconds(1100))
        #expect(debug.snapshot == DebugSnapshot())
        #expect(view.meter == nil)
    }
}

extension WindowTests.DebugModeTests {
    @Test("같은 파일명은 순번을 붙이고 재연결, 삭제, 복구 때 다시 계산한다")
    func duplicateNames() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let windows = session.windows
        let debug = session.menu().debug
        func record(_ path: String) -> Record {
            Record(path: path, rect: session.rect, locked: false)
        }
        let layout = Layout(records: [record("/a/shared.png"), record("/b/shared.png")], floating: false)
        windows.replace(with: layout)
        debug.toggle(windows)
        defer { debug.toggle(windows) }
        func names() -> [String] {
            debug.refresh(sample: true)
            return debug.snapshot.rows.map(\.name)
        }
        #expect(names() == ["shared.png", "shared.png (2)"])
        let file = try StickerFactory.png(in: session.env.root)
        let image = try StickerImage(data: Data(contentsOf: file))
        windows.insert(record(file.path), image: image, replacing: windows.entries[0])
        #expect(names() == [file.lastPathComponent, "shared.png"])
        #expect(debug.snapshot.rows[0].status == .staticImage)
        windows.replace(with: layout)
        #expect(names() == ["shared.png", "shared.png (2)"])
        windows.removeMissing(windows.entries[0])
        #expect(names() == ["shared.png"])
        debug.toggle(windows)
        debug.toggle(windows)
        #expect(names() == ["shared.png"])
    }
}

extension WindowTests.DebugModeTests {
    @Test("화면 절전 중에는 측정을 멈추고 모든 중단 사유가 해제되면 새로 측정한다")
    func suspendDebug() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let view = try session.add(StickerFactory.webP())
        let menu = session.menu()
        let debug = menu.debug
        func send(_ name: Notification.Name) {
            session.windows.environmentChanged(Notification(name: name))
        }
        menu.toggleDebug()
        send(NSWorkspace.screensDidSleepNotification)
        let paused = debug.snapshot
        try await Task.sleep(for: .milliseconds(2200))
        #expect(debug.enabled)
        #expect(!debug.measuring)
        #expect(debug.snapshot == paused)
        #expect(view.meter == nil)
        #expect(debug.panel?.isVisible != true)
        send(Notification.Name("com.apple.screenIsLocked"))
        send(NSWorkspace.willSleepNotification)
        send(NSWorkspace.sessionDidResignActiveNotification)
        send(NSWorkspace.screensDidWakeNotification)
        send(NSWorkspace.didWakeNotification)
        send(Notification.Name("com.apple.screenIsUnlocked"))
        debug.refresh()
        #expect(view.meter == nil)
        send(NSWorkspace.sessionDidBecomeActiveNotification)
        #expect(debug.snapshot.cpu == "측정 중")
        #expect(debug.panel?.isVisible == true)
        let meter = try #require(view.meter)
        #expect(meter.fps == nil)
        send(NSWorkspace.sessionDidBecomeActiveNotification)
        #expect(view.meter === meter)
        try await waitFor("복귀 후 측정") { meter.fps != nil && debug.snapshot.cpu.hasSuffix("%") }
    }
}

extension WindowTests.DebugModeTests {
    @Test("중단 중 디버그 모드를 켰다가 끄면 복귀해도 측정하지 않는다")
    func toggleWhileSuspended() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let menu = session.menu()
        let debug = menu.debug
        for (pause, resume) in [
            (Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked")),
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        ] {
            session.windows.environmentChanged(Notification(name: pause))
            menu.toggleDebug()
            #expect(debug.enabled && !debug.measuring)
            #expect(debug.panel == nil)
            menu.toggleDebug()
            session.windows.environmentChanged(Notification(name: resume))
            #expect(!debug.enabled && !debug.measuring)
            #expect(debug.panel == nil)
        }
    }
}

extension WindowTests.DebugModeTests {
    @Test("짧은 마지막 페이지에서 필드를 재사용하고 화면이나 목록이 작아지면 정리한다")
    func pageFields() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let menu = session.menu()
        menu.toggleDebug()
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var data = DebugSnapshot(rows: (0..<137).map { .init(name: "item-\($0)", status: .staticImage) })
        weak var released: NSTextField?
        do {
            let panel = try #require(menu.debug.panel)
            let content = try #require(panel.contentView)
            func fields() -> [NSTextField] { content.subviews.compactMap { $0 as? NSTextField } }
            panel.show(data, in: area, page: 0)
            let first = fields()
            let full = first.count
            #expect(first.filter { $0.stringValue == "●" }.count == 136)
            panel.show(data, in: area, page: 1)
            let last = fields()
            #expect(last.count == full)
            #expect(last.contains { $0.stringValue == "137개" && $0.alignment == .right })
            #expect(last.contains { $0.stringValue == "2 / 2" })
            #expect(last.filter { $0.isHidden }.count == 405)
            #expect(last.contains { !$0.isHidden && $0.stringValue == "item-136" })
            panel.show(data, in: area, page: 2)
            #expect(fields().allSatisfy { !$0.isHidden })
            let reused = Set(first.map(ObjectIdentifier.init)).intersection(fields().map(ObjectIdentifier.init))
            #expect(reused.count == full)
            panel.show(data, in: area, page: 3)
            #expect(fields().filter { $0.isHidden }.count == 405)
            panel.show(data, in: CGRect(x: 0, y: 0, width: 324, height: 900), page: 0)
            #expect(fields().count == full - 102 * 3)
            data.rows = Array(data.rows.prefix(2))
            panel.show(data, in: area, page: 0)
            #expect(fields().count == full - 134 * 3 - 1)
            data.rows.removeAll()
            panel.show(data, in: area, page: 0)
            #expect(fields().count == full - 136 * 3)
            released = fields().first
        }
        menu.toggleDebug()
        try await waitFor("필드 해제") { released == nil }
    }
}

extension WindowTests.DebugModeTests {
    @Test("상태별 문구와 색상을 구분하고 중지 사유의 내용은 색상에 영향을 주지 않는다")
    func statusPresentation() {
        let cases: [(PlaybackStatus, String, NSColor)] = [
            (.staticImage, "일반 이미지", .white),
            (.measuring, "측정 중", .lightGray),
            (.playing(24), "재생 중 24 FPS", .systemGreen),
            (.paused("가려짐"), "가려짐 0 FPS", .systemYellow),
            (.paused("연결 실패"), "연결 실패 0 FPS", .systemYellow),
            (.waiting, "프레임 대기 중 0 FPS", .systemYellow),
            (.decodingFailed, "디코딩 실패 0 FPS", .systemRed),
            (.unavailable, "미확인", .lightGray)
        ]
        for (status, text, color) in cases {
            #expect(status.text == text)
            #expect(status.color == color)
        }
    }
}

struct DebugHardwareTests {
    @Test("CPU 모델과 물리 코어 수, GPU 모델을 표시한다")
    func available() {
        let info = DebugHardware(model: "Apple M4", cores: 10, gpuName: "Apple M4")
        #expect(info.cpu == "Apple M4 (10코어)")
        #expect(info.gpu == "Apple M4")
    }

    @Test("코어 수가 없거나 유효하지 않으면 모델명만 표시한다", arguments: [nil, 0, -1] as [Int32?])
    func missingCores(_ cores: Int32?) {
        let info = DebugHardware(model: "Apple M4", cores: cores, gpuName: "Apple M4")
        #expect(info.cpu == "Apple M4")
    }

    @Test("전체 조회 실패 시 두 항목 모두 확인 불가로 표시한다")
    func unavailable() {
        let info = DebugHardware(model: nil, cores: nil, gpuName: nil)
        #expect(info.cpu == "확인 불가")
        #expect(info.gpu == "확인 불가")
    }

    @Test("CPU와 GPU 조회 실패는 각각 독립적으로 처리한다")
    func partialFailure() {
        let noGPU = DebugHardware(model: "Apple M4", cores: 10, gpuName: nil)
        #expect(noGPU.cpu == "Apple M4 (10코어)")
        #expect(noGPU.gpu == "확인 불가")
        let noCPU = DebugHardware(model: nil, cores: 10, gpuName: "Apple M4")
        #expect(noCPU.cpu == "확인 불가")
        #expect(noCPU.gpu == "Apple M4")
    }
}
