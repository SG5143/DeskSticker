import Cocoa
import Testing
@testable import DeskSticker

@Suite("움직이는 스티커의 투명 여백")
struct AnimationMaskTests {
    @Test("첫 장에는 없고 뒤쪽 프레임에만 나오는 부분도 재생 범위에 포함한다")
    func movingArea() async throws {
        let file = try StickerFactory.webP()
        let result = await AnimationMaskReader.shared.read(file)
        let mask = try #require(result)
        let frame = CGRect(x: -200, y: 40, width: 2048, height: 1024)
        for index in [0, 1, 5] {
            let area = CGRect(x: frame.minX + CGFloat(index * 300 + 125), y: frame.midY, width: 1, height: 1)
            #expect(mask.intersects(area, in: frame))
        }
        #expect(!mask.intersects(CGRect(x: frame.maxX - 6, y: frame.minY, width: 6, height: 1024), in: frame))
    }

    @Test("아래쪽 6포인트만 투명한 그림은 확대해도 위아래를 구분한다")
    func bottomMargin() throws {
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let canvas = try #require(CGContext(data: nil, width: 432, height: 432,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format))
        canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 0.1)
        canvas.fill(CGRect(x: 0, y: 12, width: 432, height: 420))
        let mask = try #require(AnimationMask(canvas: canvas))
        for size in [216, 432] {
            let frame = CGRect(x: -300, y: 70, width: size, height: size)
            let sticker = WindowCoverage(number: 2, bounds: frame, canCover: false)
            func covered(_ offset: CGFloat) -> Bool {
                let front = WindowCoverage(number: 1, bounds: frame.offsetBy(dx: 0, dy: offset), canCover: true)
                return WindowCoverage.covered(2, in: [front, sticker]) { mask }
            }
            let margin = CGFloat(size) / 36
            #expect(covered(-margin))
            #expect(!covered(-margin - 1))
            #expect(!covered(margin))
        }
    }
}

extension WindowTests {
    @Test("투명 여백만 보이면 멈추고 그림이 드러나면 다시 재생한다", arguments: ["webp", "gif"])
    @MainActor static func transparentMargin(_ ext: String) async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let file = try ext == "webp" ? StickerFactory.webP() : StickerFactory.gif(in: session.env.root)
        let view = try session.add(file)
        let panel = try #require(view.window)
        let menu = session.menu()
        menu.toggleDebug()
        try await waitFor("재생 시작") { (view.meter?.fps ?? 0) > 0 }
        let frame = CGRect(x: 0, y: 0, width: 216, height: 108)
        let sticker = WindowCoverage(number: panel.windowNumber, bounds: frame, canCover: false)
        let cover = WindowCoverage(number: -1, bounds: frame.offsetBy(dx: 0, dy: -6), canCover: true)
        session.windows.windowSnapshot = { [cover, sticker] }
        try await waitFor("투명 여백만 남으면 정지") { view.pauseReason == "가려짐" }
        let items = try #require(menu.status.menu)
        menu.menuNeedsUpdate(items)
        #expect(items.items.contains { $0.title.contains("가려짐 0 FPS") })
        let partial = WindowCoverage(number: -1, bounds: frame.offsetBy(dx: 0, dy: -60), canCover: true)
        session.windows.windowSnapshot = { [partial, sticker] }
        session.windows.refreshCoverage()
        try await waitFor("그림이 보이면 재생") { view.pauseReason == nil && (view.meter?.fps ?? 0) > 0 }
    }
}
