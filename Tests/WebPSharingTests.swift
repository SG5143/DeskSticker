import Cocoa
import Testing
@testable import DeskStickerUI

@MainActor
struct WebPSharingTests {
    private func frame(_ frames: WebPFrames, _ index: Int, _ size: Int) async -> CGImage? {
        await withCheckedContinuation { continuation in
            frames.request(index, maxPixel: size) { continuation.resume(returning: $0?.pixels) }
        }
    }

    @Test("다른 경로의 WebP 사본은 같은 크기만 공유하고 파일 교체 시 구분한다")
    func copies() async throws {
        let env = try TestEnvironment()
        let original = try StickerFactory.webP()
        let copy = env.root.appendingPathComponent("copy.webp")
        try FileManager.default.copyItem(at: original, to: copy)
        let loader = StickerImageLoader()
        let a = try await loader.load(original)
        let b = try await loader.load(copy)
        guard case let .webP(first, _, initial, _) = a.image,
              case let .webP(second, _, duplicate, _) = b.image else {
            Issue.record("WebP 로드 실패")
            return
        }
        #expect(first !== second)
        #expect(initial.pixels === duplicate.pixels)
        async let left = frame(first, 2, 312)
        async let right = frame(second, 2, 312)
        let (x, y) = await (left, right)
        #expect(x != nil && x === y)
        let large = await frame(first, 2, 624)
        #expect(large?.width == 624)
        let unchanged = await frame(second, 2, 312)
        #expect(unchanged === y)
        let restored = await frame(first, 2, 312)
        #expect(restored === y)
        try Data([1, 2]).write(to: copy, options: .atomic)
        await #expect(throws: CocoaError.self) { try await loader.load(copy) }
    }

    @Test("마지막 사용자가 사라지면 공유 캐시를 해제한다")
    func release() async throws {
        let loader = StickerImageLoader()
        let file = try StickerFactory.webP()
        func loadPixels() async throws -> CGImage {
            let item = try await loader.load(file)
            guard case let .webP(_, _, first, _) = item.image else { throw CocoaError(.fileReadCorruptFile) }
            return first.pixels
        }
        let first = try await loadPixels()
        let next = try await loadPixels()
        #expect(first !== next)
    }
}

extension WindowTests {
    @Test("같은 WebP를 등록한 두 창의 고정과 재생 중단, 삭제는 서로 독립적이다")
    @MainActor static func independentCopies() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let url = try StickerFactory.webP()
        await session.manager.importFiles([url, url], displayType: .overlay)
        let entries = session.windows.entries
        try #require(entries.count == 2)
        let first = try #require(entries[0].view)
        let second = try #require(entries[1].view)
        #expect(entries[0].record.path != entries[1].record.path)
        let position = second.window?.frame
        first.lock()
        #expect(first.locked && !second.locked)
        #expect(second.window?.frame == position)
        try await waitFor("두 사본 재생") { first.pauseReason == nil && second.pauseReason == nil }
        let panel = try #require(first.window)
        panel.orderOut(nil)
        session.windows.refreshCoverage()
        try await waitFor("첫 사본만 가림") { first.pauseReason == "가려짐" && second.pauseReason == nil }
        let paused = first.image
        let previous = second.image
        try await waitFor("다른 사본 재생") { second.image !== previous }
        #expect(first.image === paused)
        panel.orderFrontRegardless()
        try await waitFor("첫 사본 재개") { first.pauseReason == nil && first.image !== paused }
        session.windows.remove(first)
        let current = second.image
        try await waitFor("삭제 후 재생") { second.image !== current }
    }
}
