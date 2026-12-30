import Cocoa
import Testing

@testable import DeskStickerUI

@Suite("WebP 캐시와 병렬 처리")
@MainActor struct WebPCacheTests {
    let queue = OperationQueue()
    let first: WebPFrames
    let second: WebPFrames

    init() throws {
        queue.maxConcurrentOperationCount = 2
        first = WebPFrames(try StickerFactory.source(), queue: queue)
        second = WebPFrames(try StickerFactory.source(), queue: queue)
    }

    @Test("같은 원본만 순서대로 처리한다")
    func dependencies() async throws {
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        var results = [Int]()
        first.request(0, maxPixel: 156) { _ in results.append(0) }
        first.request(1, maxPixel: 156) { _ in results.append(1) }
        second.request(2, maxPixel: 312) { _ in results.append(2) }
        let independent = queue.operations.filter { $0.dependencies.isEmpty }
        #expect(independent.count == 2)
        queue.isSuspended = false
        try await waitFor("세 요청 완료") { results.count == 3 }
        #expect(results.filter { $0 != 2 } == [0, 1])
    }

    @Test("디코딩이 밀려도 다른 스티커의 캐시를 바로 사용한다")
    func cacheHit() async throws {
        var widths = [Int]()
        second.request(2, maxPixel: 312) { widths.append($0?.pixels.width ?? 0) }
        try await waitFor("캐시 준비") { widths.count == 1 }
        widths.removeAll()
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        first.request(0, maxPixel: 624) { widths.append($0?.pixels.width ?? 0) }
        second.request(2, maxPixel: 312) { widths.append($0?.pixels.width ?? 0) }
        try await waitFor("캐시된 프레임 표시") { !widths.isEmpty }
        #expect(widths == [312])
        queue.isSuspended = false
        try await waitFor("새 프레임 표시") { widths.count == 2 }
        #expect(widths == [312, 624])
    }

    @Test("같은 프레임도 요청한 해상도에 맞춰 다시 처리한다")
    func resolution() async throws {
        var widths = [Int]()
        for (index, width) in [312, 624, 156].enumerated() {
            first.request(0, maxPixel: width) { widths.append($0?.pixels.width ?? 0) }
            try await waitFor("해상도 변경") { widths.count > index }
        }
        #expect(widths == [312, 624, 156])
    }
}

extension WebPCacheTests {
    @Test("여러 스티커의 캐시를 동시에 교체해도 요청한 크기를 유지한다")
    func concurrentCacheChanges() async throws {
        let sizes = [156, 312, 156, 624, 312, 156]
        var firstWidths = [Int]()
        var secondWidths = [Int]()
        for size in sizes {
            first.request(0, maxPixel: size) { firstWidths.append($0?.pixels.width ?? 0) }
            second.request(0, maxPixel: size * 2) { secondWidths.append($0?.pixels.width ?? 0) }
        }
        try await waitFor("모든 프레임 처리") {
            firstWidths.count == sizes.count && secondWidths.count == sizes.count
        }
        #expect(firstWidths.sorted() == sizes.sorted())
        #expect(secondWidths.sorted() == sizes.map { $0 * 2 }.sorted())
    }
}

#if DEBUG
extension WebPCacheTests {
    @Test("캐시에서 제거된 키를 정리하고 재등록과 해상도 변경 시 다른 원본을 보존한다")
    func evictionAndResize() async throws {
        func load(_ frames: WebPFrames, _ index: Int, _ size: Int) async throws {
            let frame = await withCheckedContinuation { continuation in
                frames.request(index, maxPixel: size) { continuation.resume(returning: $0) }
            }
            #expect(frame?.pixels.width == size)
        }
        try await load(second, 0, 156)
        try await load(first, 0, 156)
        try await load(first, 3, 156)
        #expect(first.trackedFrameCount == 2)
        for _ in 0..<5 {
            first.evictForTesting(0)
            first.evictForTesting(0)
            #expect(first.trackedFrameCount == 1)
            try await load(first, 0, 156)
            #expect(first.trackedFrameCount == 2)
        }
        try await load(first, 0, 312)
        #expect(first.trackedFrameCount == 1)
        #expect(second.trackedFrameCount == 1)
        first.evictForTesting(0)
        #expect(first.trackedFrameCount == 0)
    }
}
#endif
