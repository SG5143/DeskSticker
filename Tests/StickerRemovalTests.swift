import Cocoa
import Testing

@testable import DeskStickerUI

extension WindowTests {
    @Suite("스티커 삭제와 재연결")
    @MainActor struct StickerRemovalTests {
        @Test("누락된 항목을 다시 연결해도 다른 창과 순서가 유지된다")
        func reconnect() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let missing = try session.addMissing()
            let view = try session.add()
            let other = try #require(session.windows.entries.last)
            await session.manager.importFiles([URL(fileURLWithPath: other.record.path)], replacing: missing)
            #expect(session.windows.entries.count == 2)
            #expect(session.windows.entries.last === other)
            #expect(session.windows.entries.first?.view != nil)
            #expect(other.view === view)
        }

        @Test("스티커를 삭제해도 다른 창과 직전 설정이 남는다")
        func removeSticker() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            session.manager.toggleLevel()
            let keep = try session.add()
            let remove = try session.add()
            #expect(keep.window?.level == DisplayType.desktop.windowLevel)
            session.manager.toggleLevel()
            #expect(keep.window?.level == .floating)
            #expect(remove.window?.level == .floating)
            #expect(session.windows.layout.records.allSatisfy { $0.displayType == .overlay })
            let first = try #require(session.windows.entries.first)
            remove.removeSticker()
            session.manager.flushSaves()
            let saved = try session.store.read(session.store.current)
            #expect(saved.floating)
            #expect(saved.records.first?.displayType == .overlay)
            #expect(saved.records.count == 1)
            #expect(saved.records.first?.path == first.record.path)
            #expect(try session.store.read(session.store.previous).records.count == 2)
        }

        @Test("누락된 항목만 목록에서 삭제하고 정상 파일은 보존한다")
        func removeMissing() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let missing = try session.addMissing()
            _ = try session.add()
            let present = try #require(session.windows.entries.last)
            let items = try session.itemSettings()
            let row = try #require(items.rows.first { $0.entry.panel == nil })
            let choices = items.actions(for: row.entry)
            #expect(choices.items.count == 2)
            let target = try #require(choices.items.last?.representedObject as? StickerEntry)
            #expect(target === missing)
            try await session.manager.removeMissing(present)
            #expect(session.windows.entries.count == 2)
            try await session.manager.removeMissing(target)
            #expect(session.windows.entries.first === present)
            session.manager.flushSaves()
            let saved = try session.store.read(session.store.current)
            #expect(saved.records.count == 1)
            #expect(saved.records.first?.path == present.record.path)
            #expect(try session.store.read(session.store.previous).records.count == 2)
            #expect(FileManager.default.fileExists(atPath: present.record.path))
            #expect(items.rows.allSatisfy { $0.entry.panel != nil })
        }
    }
}
