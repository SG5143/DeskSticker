import Cocoa
import Testing

@testable import DeskSticker

@MainActor
@Suite("항목별 표시와 입력")
struct OverlayTests {
    @Test("표시 유형에 따라 일반 창의 앞과 뒤로 분리한다")
    func levels() {
        #expect(DisplayType.desktop.windowLevel.rawValue < NSWindow.Level.normal.rawValue)
        #expect(DisplayType.overlay.windowLevel == .floating)
    }

    @Test("고정과 편집 모드가 다른 항목의 입력 상태를 변경하지 않는다", arguments: [true, false])
    func input(_ locked: Bool) throws {
        let env = try TestEnvironment()
        var item = env.item
        item.locked = locked
        let desktop = StickerEntry(item)
        let overlay = StickerEntry(item)
        overlay.setDisplayType(.overlay)
        for _ in 0..<3 {
            #expect(overlay.passesThrough && !overlay.canEdit && !overlay.routesLockedClick)
            overlay.toggleOverlayEditing()
            #expect(!overlay.passesThrough)
            #expect(overlay.canEdit == !locked)
            #expect(overlay.routesLockedClick == locked)
            overlay.toggleLock()
            #expect(overlay.canEdit == locked)
            overlay.toggleLock()
            overlay.toggleOverlayEditing()
            #expect(overlay.snapshot.locked == locked)
            #expect(desktop.canEdit == !locked)
            #expect(desktop.routesLockedClick == locked)
            #expect(desktop.snapshot == item)
        }
        overlay.toggleOverlayEditing()
        overlay.setDisplayType(.desktop)
        overlay.toggleOverlayEditing()
        #expect(!overlay.editingOverlay && !overlay.passesThrough)
        #expect(overlay.snapshot == item)
    }

    @Test("편집 상태는 저장하지 않고 개별 표시 유형과 고정 상태만 복원한다")
    func restore() throws {
        let env = try TestEnvironment()
        let windows = StickerWindows()
        windows.replace(with: Layout(records: [env.item, env.item], floating: true))
        let second = windows.entries[1]
        second.setDisplayType(.overlay)
        second.toggleLock()
        second.toggleOverlayEditing()
        #expect(second.canEdit)
        try env.store.save(windows.layout)
        windows.replace(with: try env.store.read(env.store.current))
        #expect(windows.entries[0].routesLockedClick)
        #expect(windows.entries[1].passesThrough)
        #expect(!windows.entries[1].record.locked)
        #expect(windows.layout.records.map(\.displayType) == [.desktop, .overlay])
    }
}

extension WindowTests {
    @MainActor
    @Suite("데스크톱 스티커와 오버레이 동시 사용")
    struct OverlayWindowTests {
        @Test("같은 이미지의 두 창을 따로 편집하고 재시작해도 각 표시 유형이 유지된다")
        func coexist() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let manager = session.manager
            let file = try StickerFactory.png(in: session.env.root)
            try await addPair(file, manager: manager)
            let first = session.windows.entries[0]
            let second = session.windows.entries[1]
            let desktop = try #require(first.panel)
            let overlay = try #require(second.panel)
            let view = try #require(second.view)
            #expect(desktop.level == DisplayType.desktop.windowLevel)
            #expect(overlay.level == .floating && overlay.ignoresMouseEvents)
            #expect(!desktop.ignoresMouseEvents && !manager.needsRightClickAccess)
            let menu = session.menu()
            let items = try #require(menu.status.menu?.item(withTitle: "항목 관리")?.submenu)
            let edit = try #require(items.item(at: 1)?.submenu?.item(withTitle: "오버레이 편집"))
            #expect(edit.target === view)
            view.toggleOverlayEditing()
            #expect(!overlay.ignoresMouseEvents)
            view.editSize()
            #expect(!view.box.isHidden)
            view.toggleOverlayEditing()
            #expect(view.box.isHidden && overlay.ignoresMouseEvents)
            view.lock()
            #expect(!manager.needsRightClickAccess)
            var click = LockedClick()
            let passed = click.begin(view)
            #expect(!passed)
            view.switchDisplayType()
            #expect(view.locked && overlay.level == DisplayType.desktop.windowLevel)
            let captured = click.begin(view)
            #expect(captured)
            view.switchDisplayType()
            let consumed = click.end { _ in Issue.record("입력 통과 중에는 우클릭을 가로채면 안 됨") }
            #expect(consumed)
            #expect(first.panel === desktop && !desktop.ignoresMouseEvents)
            #expect(overlay.level == .floating && overlay.ignoresMouseEvents)
            try await manager.start()
            let entries = session.windows.entries
            try #require(entries.count == 2)
            #expect(entries[0].panel?.level == DisplayType.desktop.windowLevel)
            #expect(entries[1].panel?.level == .floating)
            #expect(entries[1].panel?.ignoresMouseEvents == true)
            #expect(entries[1].record.locked)
        }

        private func addPair(_ file: URL, manager: StickerManager) async throws {
            await manager.importFiles([file], displayType: .desktop)
            await manager.importFiles([file], displayType: .overlay)
            try #require(manager.windows.entries.count == 2)
        }
    }
}
