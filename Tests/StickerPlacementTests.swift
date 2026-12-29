import Cocoa
import Testing

@testable import DeskStickerUI

@Suite("모니터 변경")
struct StickerPlacementTests {
    let main = CGRect(x: 0, y: 60, width: 1440, height: 810)
    let left = CGRect(x: -1920, y: -200, width: 1920, height: 1080)

    @Test("왼쪽 모니터를 분리하면 남은 화면으로 이동한다")
    func disconnect() {
        let frame = CGRect(x: -1500, y: 100, width: 110, height: 80)
        #expect(StickerPlacement.adjusted(frame, screens: [main, left]) == frame)
        let moved = StickerPlacement.adjusted(frame, screens: [main])
        #expect(moved.origin == CGPoint(x: 0, y: 100))
        #expect(moved.size == frame.size)
    }

    @Test("화면 일부만 걸친 스티커도 메뉴 막대와 Dock 안쪽으로 옮긴다")
    func partial() {
        let frame = CGRect(x: 1439, y: 10, width: 80, height: 120)
        let result = StickerPlacement.adjusted(frame, screens: [main])
        #expect(result.maxX == main.maxX)
        #expect(result.minY == main.minY)
        #expect(main.contains(result))
    }

    @Test("두 화면에 걸치면 더 많이 보이는 화면을 선택한다")
    func largestOverlap() {
        let frame = CGRect(x: -90, y: 840, width: 100, height: 100)
        let result = StickerPlacement.adjusted(frame, screens: [main, left])
        #expect(left.contains(result))
        #expect(result.maxY == left.maxY)
    }

    @Test("모든 화면 밖이면 가까운 모니터를 선택한다")
    func nearest() {
        let frame = CGRect(x: -2200, y: 100, width: 100, height: 100)
        #expect(StickerPlacement.adjusted(frame, screens: [main, left]).minX == left.minX)
    }

    @Test("해상도가 낮아지면 비율을 유지하며 화면 안에 맞춘다")
    func shrink() {
        let frame = CGRect(x: 90, y: 20, width: 2400, height: 1200)
        let result = StickerPlacement.adjusted(frame, screens: [main])
        #expect(main.contains(result))
        #expect(result.size == CGSize(width: 1440, height: 720))
    }

    @Test("화면 정보가 없으면 저장된 위치를 유지한다")
    func noScreens() {
        let frame = CGRect(x: -20, y: -90, width: 60, height: 80)
        #expect(StickerPlacement.adjusted(frame, screens: []) == frame)
        #expect(StickerPlacement.adjusted(frame, screens: [.zero]) == frame)
    }

    @Test("같은 모서리에 몰린 스티커를 나란히 배치한다")
    func avoidOverlap() {
        let frame = CGRect(x: 2200, y: 50, width: 100, height: 100)
        let first = StickerPlacement.adjusted(frame, screens: [main])
        let second = StickerPlacement.adjusted(frame, screens: [main], occupied: [first])
        #expect(main.contains(second))
        #expect(!first.intersects(second))
    }
}

extension WindowTests {
    @Test("고정된 스티커도 화면 안으로 이동하고 변경된 위치를 저장한다")
    @MainActor static func lockedStickerRelocation() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let sticker = try session.add()
        sticker.lock()
        let panel = try #require(sticker.window)
        let area = CGRect(x: panel.frame.maxX + 10, y: panel.frame.minY, width: 180, height: 160)
        session.windows.fitToDisplays([StickerDisplay(id: "temporary", frame: area, visible: area)])
        #expect(area.contains(panel.frame))
        #expect(panel.ignoresMouseEvents)
        session.manager.flushSaves()
        let stored = try session.store.read(session.store.current)
        #expect(stored.records.first?.rect == panel.frame)
        #expect(stored.records.first?.locked == true)
    }
}

extension WindowTests {
    @Test("화면 변경 알림을 받으면 화면 밖의 창을 다시 배치한다")
    @MainActor static func screenNotification() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let sticker = try session.add()
        let window = try #require(sticker.window)
        let areas = NSScreen.screens.map { $0.visibleFrame }
        let edge = try #require(areas.map { $0.minX }.min())
        window.setFrameOrigin(CGPoint(x: edge - 40, y: window.frame.minY))
        try #require(window.frame.minX < edge)
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        try await waitFor("화면 안으로 복귀") { areas.contains { $0.contains(window.frame) } }
    }
}

extension WindowTests {
    @Suite("모니터 재연결")
    @MainActor struct ReconnectionTests {
        let session: StickerSession
        let external: StickerDisplay
        let laptop: StickerDisplay

        init() async throws {
            session = try await StickerSession()
            let area = session.rect.insetBy(dx: -60, dy: -60)
            external = StickerDisplay(id: "external", frame: area, visible: area)
            let small = CGRect(x: area.maxX + 20, y: area.minY, width: 60, height: 60)
            laptop = StickerDisplay(id: "laptop", frame: small, visible: small)
            let screens = [external, laptop]
            session.windows.connectedDisplays = { screens }
        }

        @Test("분리 중 자동 이동과 저장이 발생해도 재연결하면 위치와 크기를 복원한다")
        func reconnect() throws {
            defer { session.close() }
            let view = try session.add()
            view.lock()
            let panel = try #require(view.window)
            let original = panel.frame
            panel.setFrameOrigin(laptop.frame.origin)
            session.windows.fitToDisplays([laptop])
            #expect(laptop.visible.contains(panel.frame))
            #expect(panel.frame.width < original.width)
            session.manager.toggleLevel()
            session.windows.fitToDisplays([laptop, external])
            #expect(panel.frame == original)
            #expect(panel.ignoresMouseEvents)
        }

        @Test("삭제 후 모니터를 분리하고 앱을 다시 켜도 삭제 전 설정을 복구할 수 있다")
        func preserveDeletionHistory() async throws {
            defer { session.close() }
            let kept = try session.add()
            let removed = try session.add()
            let store = session.store
            session.manager.flushSaves()
            let before = try Data(contentsOf: store.current)
            session.manager.remove(removed)

            session.windows.fitToDisplays([laptop])
            let moved = try #require(kept.window?.frame)
            #expect(laptop.visible.contains(moved))
            session.manager.flushSaves()
            for file in [store.current, store.backup] {
                let saved = try store.read(file)
                #expect(saved.records.count == 1)
                #expect(saved.records.first?.rect == moved)
            }
            #expect(try Data(contentsOf: store.previous) == before)

            session.manager.save(reason: .automatic)
            let remaining = [laptop]
            session.windows.connectedDisplays = { remaining }
            try await session.manager.start()
            session.windows.fitToDisplays([external, laptop])
            #expect(try Data(contentsOf: store.previous) == before)
            let restored = try store.read(store.previous)
            #expect(restored.records.count == 2)

            session.manager.flushSaves()
            let reconnected = try Data(contentsOf: store.current)
            session.manager.toggleLevel()
            session.manager.flushSaves()
            #expect(try Data(contentsOf: store.previous) == reconnected)
        }

        @Test("분리한 상태로 앱을 다시 시작해도 원래 모니터를 기억한다")
        func restart() async throws {
            defer { session.close() }
            let view = try session.add()
            let original = try #require(view.window?.frame)
            session.windows.fitToDisplays([laptop])
            let remaining = [laptop]
            session.windows.connectedDisplays = { remaining }
            try await session.manager.start()
            let panel = try #require(session.windows.entries.first?.panel)
            #expect(laptop.visible.contains(panel.frame))
            session.windows.fitToDisplays([external, laptop])
            #expect(panel.frame == original)
        }

        @Test("모니터 배치가 달라져도 화면 안의 상대 위치를 유지한다")
        func changedOrigin() throws {
            defer { session.close() }
            let view = try session.add()
            let panel = try #require(view.window)
            let original = panel.frame
            session.windows.fitToDisplays([laptop])
            let moved = external.frame.offsetBy(dx: -100, dy: 60)
            session.windows.fitToDisplays([
                StickerDisplay(id: external.id, frame: moved, visible: moved), laptop,
            ])
            #expect(panel.frame == original.offsetBy(dx: -100, dy: 60))
        }

        @Test("분리 중 직접 옮기면 새 위치를 유지한다")
        func manualMove() throws {
            defer { session.close() }
            let view = try session.add()
            let panel = try #require(view.window)
            let expanded = laptop.frame.insetBy(dx: -40, dy: -40)
            let display = StickerDisplay(id: laptop.id, frame: expanded, visible: expanded)
            session.windows.fitToDisplays([display])
            let remaining = [display]
            session.windows.connectedDisplays = { remaining }
            panel.setFrameOrigin(CGPoint(x: expanded.minX + 30, y: expanded.minY + 30))
            session.windows.rememberUserPlacement(view)
            let chosen = panel.frame
            session.windows.fitToDisplays([external, display])
            #expect(panel.frame == chosen)
        }
    }
}
