import Cocoa
import Testing

@testable import DeskStickerUI

@Suite("이미지 파일 읽기")
struct StickerImageLoaderTests {
    @Test("메인 스레드 밖에서 읽은 데이터를 그대로 보관한다")
    @MainActor func backgroundRead() async throws {
        let env = try TestEnvironment()
        let bytes = try Data(contentsOf: StickerFactory.webP())
        let loader = StickerImageLoader { _ in
            #expect(!Thread.isMainThread)
            return bytes
        }
        let loaded = try await loader.load(URL(fileURLWithPath: env.item.path), archiveIn: env.store.root)
        let saved = try Data(contentsOf: URL(fileURLWithPath: loaded.path))
        #expect(saved == bytes)
    }

    @Test("손상된 이미지는 보관하지 않는다")
    func invalidImage() async throws {
        let env = try TestEnvironment()
        let loader = StickerImageLoader { _ in Data([0, 1]) }
        await #expect(throws: CocoaError.self) {
            try await loader.load(URL(fileURLWithPath: env.item.path), archiveIn: env.store.root)
        }
        #expect(!FileManager.default.fileExists(atPath: env.store.images.path))
    }
}

extension WindowTests {
    @Test("여러 파일을 추가한 뒤 다시 시작해도 선택한 순서대로 표시한다")
    @MainActor static func importOrder() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let files = try [StickerFactory.gif(in: session.env.root), StickerFactory.webP(),
                         StickerFactory.png(in: session.env.root)]
        await session.manager.importFiles(files)
        let paths = session.windows.layout.records.map(\.path)
        #expect(paths.map { URL(fileURLWithPath: $0).lastPathComponent } == files.map(\.lastPathComponent))
        try await session.manager.start()
        #expect(session.windows.layout.records.map(\.path) == paths)
        #expect(session.windows.entries.compactMap { $0.view }.count == 3)
    }
}

extension WindowTests {
    @Test("백그라운드 복구 결과를 데이터 관리에 표시하고 다음 정상 실행 때 지운다")
    @MainActor static func recoveryNotice() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let menu = session.menu()
        _ = try session.add(displayType: .overlay)
        session.manager.flushSaves()
        let saved = try #require(session.windows.entries.first?.record)
        try Data("broken".utf8).write(to: session.store.current)
        try await session.manager.start()
        let restored = try #require(session.windows.entries.first)
        #expect(restored.record.path == saved.path)
        #expect(restored.panel?.level == .floating)
        #expect(restored.panel?.ignoresMouseEvents == false)
        #expect(session.manager.recoveryMessage != nil)
        #expect(session.store.recoveryMessage == nil)
        menu.openSettings()
        menu.settings?.select(.data)
        let data = try #require(menu.settings?.page as? DataSettings)
        #expect(!data.notice.isHidden && data.notice.stringValue == session.manager.recoveryMessage)
        try await session.manager.start()
        #expect(session.manager.recoveryMessage == nil)
        #expect(data.notice.isHidden)
    }
}

extension WindowTests {
    @MainActor
    @Test("복구 중 정지 이미지만 미리 읽고 손상과 누락이 있어도 순서를 유지한다")
    static func restoreWithPrefetch() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let png = try StickerFactory.png(in: session.env.root)
        let web = try StickerFactory.webP()
        let broken = session.env.root.appendingPathComponent("bad.png")
        try Data([1]).write(to: broken)
        let missing = session.env.root.appendingPathComponent("missing.jpg")
        let still = await StickerImageLoader.prefetchStill(png, maxPixel: 8)
        #expect(still?.pixels.width == 8)
        #expect(still?.size == CGSize(width: 16, height: 16))
        #expect(await StickerImageLoader.prefetchStill(png, maxPixel: 2049) == nil)
        #expect(await StickerImageLoader.prefetchStill(web, maxPixel: 312) == nil)
        let files = [web, png, missing, broken, png]
        let records = files.map { Record(path: $0.path, rect: session.rect, locked: false) }
        try session.store.save(Layout(records: records, floating: false))
        try await session.manager.start()
        let entries = session.windows.entries
        try #require(entries.map { URL(fileURLWithPath: $0.record.path).lastPathComponent } == files.map(\.lastPathComponent))
        #expect(entries.map { $0.view != nil } == [true, true, false, false, true])
        #expect(!entries[2].unreadable && entries[3].unreadable)
    }
}
