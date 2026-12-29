import Cocoa
import Testing

@testable import DeskStickerUI

@Suite("WebP 읽기 실패")
@MainActor struct WebPFailureTests {
    @Test("첫 장과 중간 프레임이 깨져도 다음 정상 프레임으로 이어진다")
    func skipDamagedFrames() async throws {
        let source = try StickerFactory.source()
        let (frames, first) = try WebPFrames.prepare(source, maxPixel: 156) { source, index, options in
            guard index == 1 || index == 4 else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, index, options)
        }
        #expect(first.index == 1)
        var indices = [Int]()
        for start in [2, 5] {
            let next = await withCheckedContinuation { continuation in
                frames.request(start, maxPixel: 156, advancing: true) {
                    continuation.resume(returning: $0)
                }
            }
            indices.append(try #require(next).index)
        }
        #expect(indices == [4, 1])
    }

    @Test("모든 프레임이 깨지면 한 바퀴만 확인하고 오류를 알린다")
    func noReadableFrame() throws {
        let source = try StickerFactory.source()
        var attempts = [Int]()
        #expect(throws: CocoaError.self) {
            try WebPFrames.prepare(source, maxPixel: 156) { _, index, _ in
                attempts.append(index)
                return nil
            }
        }
        #expect(attempts == Array(0..<CGImageSourceGetCount(source)))
    }

    @Test("한 장만 정상이라면 같은 그림을 계속 재생하지 않는다")
    func onlyOneFrame() async throws {
        let source = try StickerFactory.source()
        let (frames, _) = try WebPFrames.prepare(source, maxPixel: 156) { source, index, options in
            guard index == 0 else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, index, options)
        }
        var finished = false
        frames.request(1, maxPixel: 156, advancing: true) { frame in
            #expect(frame == nil)
            finished = true
        }
        try await waitFor("다음 프레임 없음") { finished }
    }
}

extension WindowTests {
    @Test("보관한 WebP가 손상되면 빈 창 대신 다시 연결할 메뉴가 남는다")
    @MainActor static func damagedWebP() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let path = try session.store.archive(StickerFactory.webP())
        try Data("RIFF0000WEBP".utf8).write(to: URL(fileURLWithPath: path))
        let record = Record(path: path, rect: session.rect, locked: true)
        try session.store.save(Layout(records: [record], floating: true))
        try await session.manager.start()
        let entry = try #require(session.windows.entries.first)
        #expect(entry.panel == nil)
        #expect(entry.record.locked)
        #expect(entry.record.rect == session.rect)
        let items = try session.itemSettings()
        let damaged = try #require(items.rows.first { $0.entry.unreadable })
        #expect(items.actions(for: damaged.entry).items.first?.action == #selector(ItemSettings.reconnect(_:)))
        await session.manager.importFiles([try StickerFactory.webP()], replacing: entry)
        #expect(session.windows.entries.first?.view?.image != nil)
        #expect(session.windows.entries.first?.view?.locked == true)
    }
}
