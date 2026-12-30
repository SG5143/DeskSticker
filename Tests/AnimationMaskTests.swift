import Cocoa
import Testing
@testable import DeskStickerUI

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
        let view = try session.add(file, displayType: .overlay)
        let panel = try #require(view.window)
        let menu = session.menu()
        menu.toggleDebug()
        try await waitFor("재생 시작") { (view.meter?.fps ?? 0) > 0 }
        let frame = CGRect(x: 0, y: 0, width: 216, height: 108)
        let sticker = WindowCoverage(number: panel.windowNumber, bounds: frame, canCover: false)
        let cover = WindowCoverage(number: -1, bounds: frame.offsetBy(dx: 0, dy: -6), canCover: true)
        session.windows.windowSnapshot = { [cover, sticker] }
        try await waitFor("투명 여백만 남으면 정지") { view.pauseReason == "가려짐" }
        try await waitFor("가려짐 표시") { menu.debug.snapshot.rows.contains { $0.status == .paused("가려짐") } }
        let partial = WindowCoverage(number: -1, bounds: frame.offsetBy(dx: 0, dy: -60), canCover: true)
        session.windows.windowSnapshot = { [partial, sticker] }
        session.windows.refreshCoverage()
        try await waitFor("그림이 보이면 재생") { view.pauseReason == nil && (view.meter?.fps ?? 0) > 0 }
    }
}

#if DEBUG
extension AnimationMaskTests {
    @Test("동시 요청과 경로가 다른 사본은 한 번만 계산하고 같은 경로의 교체 파일은 다시 계산한다")
    func copiesAndReplacement() async throws {
        let env = try TestEnvironment()
        defer { withExtendedLifetime(env) {} }
        let reader = AnimationMaskReader()
        let original = try StickerFactory.webP()
        let copy = env.root.appendingPathComponent("copy.webp")
        try FileManager.default.copyItem(at: original, to: copy)
        async let first = reader.read(original)
        async let second = reader.read(copy)
        let (a, b) = await (first, second)
        #expect(a?.width == 1024 && b?.width == 1024)
        #expect(await reader.decodedFrames == 6)
        let gif = try StickerFactory.gif(in: env.root)
        try Data(contentsOf: gif).write(to: copy, options: .atomic)
        let changed = await reader.read(copy)
        let area = CGRect(x: 1625, y: 512, width: 1, height: 1)
        let frame = CGRect(x: 0, y: 0, width: 2048, height: 1024)
        #expect(b?.intersects(area, in: frame) == true)
        #expect(changed?.intersects(area, in: frame) == false)
        #expect(await reader.decodedFrames == 8)
        try Data([0]).write(to: copy, options: .atomic)
        #expect(await reader.read(copy) == nil)
    }

    @Test("첫 프레임 전체가 불투명할 때만 나머지 계산을 생략할 수 있다")
    func opaqueGIF() async throws {
        let env = try TestEnvironment()
        defer { withExtendedLifetime(env) {} }
        let url = env.root.appendingPathComponent("opaque.gif")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 3, nil))
        let canvas = try #require(CGContext(data: nil, width: 65, height: 32, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for i in 0..<3 {
            canvas.setFillColor(red: CGFloat(i) / 2, green: 0, blue: 0, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: 65, height: 32))
            CGImageDestinationAddImage(dest, try #require(canvas.makeImage()), nil)
        }
        try #require(CGImageDestinationFinalize(dest))
        let reader = AnimationMaskReader()
        let result = await reader.read(url)
        let mask = try #require(result)
        #expect(mask.intersects(CGRect(x: 64, y: 31, width: 1, height: 1),
                                in: CGRect(x: 0, y: 0, width: 65, height: 32)))
        #expect(await reader.decodedFrames == 1)
    }

    @Test("취소된 요청은 캐시를 채우지 않고 다음 요청이 전체 범위를 계산한다")
    func cancelled() async throws {
        let reader = AnimationMaskReader()
        let file = try StickerFactory.webP()
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await reader.read(file)
        }.value
        #expect(cancelled == nil)
        #expect(await reader.decodedFrames == 0)
        #expect(await reader.read(file) != nil)
        #expect(await reader.decodedFrames == 6)
    }
}
#endif
