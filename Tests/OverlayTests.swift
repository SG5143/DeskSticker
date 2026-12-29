import Cocoa
import Testing

@testable import DeskStickerUI

@MainActor
@Suite("항목별 표시와 입력")
struct OverlayTests {
    @Test("표시 유형에 따라 일반 창의 앞과 뒤로 분리한다")
    func levels() {
        #expect(DisplayType.desktop.windowLevel.rawValue < NSWindow.Level.normal.rawValue)
        #expect(DisplayType.overlay.windowLevel == .floating)
    }

    @Test("한 항목의 고정과 유형 변경이 다른 항목의 입력 상태를 변경하지 않는다", arguments: [true, false])
    func input(_ locked: Bool) throws {
        let env = try TestEnvironment()
        var item = env.item
        item.locked = locked
        let desktop = StickerEntry(item)
        let overlay = StickerEntry(item)
        overlay.setDisplayType(.overlay)
        for _ in 0..<3 {
            #expect(overlay.canEdit == !locked)
            overlay.toggleLock()
            #expect(overlay.canEdit == locked)
            overlay.setDisplayType(.desktop)
            #expect(overlay.canEdit == locked)
            #expect(desktop.canEdit == !locked)
            #expect(desktop.snapshot == item)
            overlay.toggleLock()
            overlay.setDisplayType(.overlay)
        }
        overlay.setDisplayType(.desktop)
        #expect(overlay.snapshot == item)
    }

    @Test("표시 유형과 고정 상태를 복원하면 고정 해제된 오버레이를 바로 편집할 수 있다")
    func restore() throws {
        let env = try TestEnvironment()
        let windows = StickerWindows()
        windows.replace(with: Layout(records: [env.item, env.item], floating: true))
        let second = windows.entries[1]
        second.setDisplayType(.overlay)
        second.toggleLock()
        #expect(second.canEdit)
        try env.store.save(windows.layout)
        windows.replace(with: try env.store.read(env.store.current))
        #expect(!windows.entries[0].canEdit)
        #expect(windows.entries[1].canEdit)
        #expect(!windows.entries[1].record.locked)
        #expect(windows.layout.records.map(\.displayType) == [.desktop, .overlay])
    }
}

extension WindowTests {
    @MainActor
    @Suite("스티커와 오버레이 동시 사용")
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
            #expect(overlay.level == .floating && !overlay.ignoresMouseEvents)
            #expect(!desktop.ignoresMouseEvents && !manager.needsRightClickAccess)
            let menu = session.menu()
            #expect(menu.status.menu?.item(withTitle: "항목 관리") == nil)
            let items = try session.itemSettings()
            #expect(items.rows[1].entry === second)
            #expect(items.actions(for: second).item(withTitle: "크기 변경")?.isEnabled == true)
            menu.settings?.close()
            #expect(view.optionsMenu()?.item(withTitle: "오버레이 편집") == nil)
            view.editSize()
            #expect(!view.box.isHidden)
            view.lock()
            #expect(view.box.isHidden && overlay.ignoresMouseEvents)
            view.editSize()
            #expect(view.box.isHidden)
            var click = LockedClick()
            let captured = click.begin(view)
            #expect(captured)
            var opened = false
            let consumed = click.end { target in opened = target === view && target.optionsMenu() != nil }
            #expect(consumed && opened)
            view.switchDisplayType()
            #expect(view.locked && overlay.level == DisplayType.desktop.windowLevel)
            #expect(overlay.ignoresMouseEvents)
            view.switchDisplayType()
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
