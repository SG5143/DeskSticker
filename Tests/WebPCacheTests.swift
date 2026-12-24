import Cocoa
import Testing

@testable import DeskSticker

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
