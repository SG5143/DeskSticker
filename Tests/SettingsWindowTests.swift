import Cocoa
import Testing
@testable import DeskStickerUI

extension WindowTests {
    @Suite("설정 창")
    @MainActor struct SettingsWindowTests {
        @Test("설정 창을 20회 열고 닫아도 창과 메뉴가 중복되지 않고 디버그 상태가 유지된다")
        func lifetime() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let menu = session.menu()
            let original = try #require(menu.status.menu)
            #expect(menu.settings == nil)
            #expect(original.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title) ==
                ["스티커 추가하기", "오버레이 추가하기", "설정…", "디버그 모드", "종료"])
            menu.toggleDebug()
            defer { menu.toggleDebug() }
            menu.openSettings()
            let settings = try #require(menu.settings)
            let window = try #require(settings.window)
            #expect(settings.page is GeneralSettings)
            for i in 0..<20 {
                menu.openSettings()
                #expect(menu.settings?.window === window)
                #expect(window.isVisible)
                settings.select(SettingsWindowController.Section.allCases[i % 4])
                window.contentView?.layoutSubtreeIfNeeded()
                let content = try #require(settings.page?.view)
                #expect(content.frame.width >= 460)
                #expect(content.frame.height >= 400)
                settings.close()
                #expect(settings.page == nil && !window.isVisible)
            }
            #expect(menu.debug.enabled && menu.debug.panel?.isVisible == true)
            #expect(menu.status.menu === original)
        }

        @Test("검색과 유형 필터, 개별 고정 및 전체 전환을 동기화한다")
        func list() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let file = try StickerFactory.png(in: session.env.root)
            let view = try session.add(file)
            let items = try session.itemSettings()
            let second = try session.add(file, displayType: .overlay)
            #expect(items.rows.map(\.name) == ["test.png", "test.png (2)"])
            items.filter.selectedSegment = 2
            items.refresh()
            #expect(items.rows.count == 1 && items.rows.first?.entry.view === second)
            items.search.stringValue = "none"
            items.refresh()
            #expect(items.rows.isEmpty)
            items.search.stringValue = "PNG"
            items.refresh()
            let cell = try #require(items.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ItemCell)
            cell.lock.performClick(nil)
            #expect(second.locked && !view.locked)
            let entry = try #require(second.entry)
            #expect(items.actions(for: entry).items.first?.isEnabled == false)
            second.lock()
            let frame = second.window?.frame
            session.manager.setAllTypes(.desktop)
            #expect(items.rows.isEmpty)
            #expect(second.window?.frame == frame)
            #expect(session.windows.entries.allSatisfy { $0.record.displayType == .desktop })
            view.switchDisplayType()
            #expect(items.rows.first?.entry.view === view)
        }

        @Test("보관 이미지 용량과 등록 수를 구분하고 목록에서만 삭제한다")
        func data() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            _ = try session.add()
            let menu = session.menu()
            menu.openSettings()
            menu.settings?.select(.data)
            let data = try #require(menu.settings?.page as? DataSettings)
            try await waitFor("보관 이미지 집계") { data.summary?.usage?.count == 1 }
            let entry = try #require(session.windows.entries.first)
            let file = URL(fileURLWithPath: entry.record.path)
            let bytes = try Data(contentsOf: file).count
            #expect(data.summary?.usage?.bytes == Int64(bytes))
            try await session.manager.removeFromList(entry)
            #expect(session.windows.entries.isEmpty)
            #expect(FileManager.default.fileExists(atPath: file.path))
            #expect(try session.store.read(session.store.current).records.isEmpty)
            try await waitFor("삭제 후 직전 설정 확인") { data.summary?.previous == true }
            #expect(data.summary?.usage?.count == 1)
        }
    }
}

extension WindowTests.SettingsWindowTests {
    @Test("삭제 저장 실패 시 원래 창과 항목이 남고 다시 시도할 수 있다")
    func failedRemoval() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let sticker = try session.add()
        let items = try session.itemSettings()
        let entry = try #require(items.rows.first?.entry)
        session.manager.flushSaves()
        let original = try Data(contentsOf: session.store.current)
        try Data("broken".utf8).write(to: session.store.current)
        await #expect(throws: (any Error).self) { try await session.manager.removeFromList(entry) }
        #expect(session.manager.ready && items.rows.first?.entry.view === sticker)
        #expect(sticker.window?.isVisible == true)
        try original.write(to: session.store.current)
        try await session.manager.removeFromList(entry)
        #expect(items.rows.isEmpty)
    }

    @Test("많은 항목에서 스크롤한 뒤에도 마지막 행과 필터의 대상이 일치한다")
    func scrolling() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        var records = Array(repeating: session.env.item, count: 200)
        records[199].displayType = .overlay
        session.windows.replace(with: Layout(records: records, floating: false))
        let items = try session.itemSettings()
        let window = try #require(items.view.window)
        window.setContentSize(SettingsLayout.minimumSize)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(items.table.numberOfRows == 200)
        items.table.scrollRowToVisible(199)
        items.table.layoutSubtreeIfNeeded()
        let cell = try #require(items.table.view(atColumn: 0, row: 199, makeIfNecessary: true) as? ItemCell)
        #expect(cell.type.indexOfSelectedItem == 1)
        #expect(!cell.lock.isEnabled)
        items.filter.selectedSegment = 2
        items.refresh()
        #expect(items.rows.count == 1)
        #expect(items.rows.first?.name.hasSuffix("(200)") == true)
        #expect(items.rows.first?.entry === session.windows.entries.last)
    }
}

#if DEBUG
extension WindowTests.SettingsWindowTests {
    @Test("설정 미리보기는 실제 창과 저장 파일 없이 예시 목록을 표시한다")
    func previews() throws {
        _ = NSApplication.shared
        let content = SettingsPreview.full()
        content.view.layoutSubtreeIfNeeded()
        #expect(content.view.window == nil)
        let items = try #require(content.page as? ItemSettings)
        #expect(items.rows.count == 4)
        #expect(items.rows.contains { $0.name == "복심이.png (2)" })
        #expect(items.rows.allSatisfy { $0.entry.panel == nil })
        items.filter.selectedSegment = 2
        items.refresh()
        #expect(items.rows.count == 1)
        for section in SettingsContent.Section.allCases {
            content.select(section)
            content.view.layoutSubtreeIfNeeded()
            let standalone = SettingsPreview.page(section)
            standalone.view.layoutSubtreeIfNeeded()
            #expect(standalone.view.frame.size == SettingsLayout.pageSize)
            for page in [try #require(content.page), standalone] {
                #expect(page.isPreview)
                #expect(!page.manager.ready)
                let root = page.manager.store.root
                #expect(root.lastPathComponent.hasPrefix("DeskStickerPreview-"))
                #expect(!FileManager.default.fileExists(atPath: root.path))
                #expect((page as? DataSettings)?.summary == nil)
                if section != .items { checkActions(page.view) }
            }
        }
    }

    private func checkActions(_ view: NSView) {
        if let control = view as? NSControl { #expect(control.action == nil) }
        for child in view.subviews { checkActions(child) }
    }

    @Test("기본 및 최소 창 크기에서 사이드바 선택과 설정 컨트롤 배치를 유지한다")
    func settingsLayout() throws {
        _ = NSApplication.shared
        let content = SettingsPreview.full()
        let window = NSWindow(contentViewController: content)
        defer { window.contentViewController = nil }
        for size in [SettingsLayout.windowSize, SettingsLayout.minimumSize] {
            window.setContentSize(size)
            for row in [0, 1] {
                content.navigation.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                content.view.layoutSubtreeIfNeeded()
                let page = try #require(content.page)
                #expect(content.section == SettingsContent.Section.allCases[row])
                #expect(page.stack.frame.minX == SettingsLayout.contentPadding)
                #expect(page.stack.frame.maxX <= page.view.bounds.width - SettingsLayout.contentPadding)
                if row == 0 {
                    #expect(page is GeneralSettings)
                    #expect(page.stack.arrangedSubviews.last?.frame.height ?? 0 > 0)
                } else {
                    let items = try #require(page as? ItemSettings)
                    #expect(items.search.frame.width >= SettingsLayout.minimumSearchWidth)
                    #expect(items.search.frame.minX >= items.filter.frame.maxX)
                    let cell = try #require(items.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ItemCell)
                    let second = try #require(items.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? ItemCell)
                    #expect(cell.separator.isHidden && !second.separator.isHidden)
                    #expect(cell.lock.frame.height >= SettingsLayout.minimumControlHeight)
                    #expect(cell.type.frame.maxX <= cell.lock.frame.minX)
                }
            }
        }
    }
}
#endif
