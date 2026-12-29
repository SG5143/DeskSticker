import Cocoa
import Testing

@testable import DeskStickerUI

@Suite("WebP 디코딩")
@MainActor struct WebPDecodingTests {
    @Test("프레임 크기, 표시 시간과 투명 영역을 유지한다", arguments: [0, 1, 5])
    func decode(index: Int) async throws {
        let frames = WebPFrames(try StickerFactory.source())
        let limit = 312
        var result: WebPFrames.Frame?
        frames.request(index, maxPixel: limit) { result = $0 }
        try await waitFor("프레임 디코딩") { result != nil }
        let frame = try #require(result)
        #expect(frame.pixels.width == limit)
        #expect(frame.pixels.height == limit / 2)
        #expect(abs(frame.delay - 0.1) < 0.001)

        // 원본에서 타원은 프레임마다 오른쪽으로 300픽셀씩 이동
        let bitmap = NSBitmapImageRep(cgImage: frame.pixels)
        let x = (index * 300 + 125) * limit / 2048
        let center = try #require(bitmap.colorAt(x: x, y: limit / 4))
        let edge = try #require(bitmap.colorAt(x: limit - 1, y: limit / 4))
        #expect(center.alphaComponent > 0.95)
        #expect(edge.alphaComponent < 0.05)
        if index > 0 {
            let start = try #require(bitmap.colorAt(x: 10, y: limit / 4))
            #expect(start.alphaComponent < 0.05)
        }
    }
}
