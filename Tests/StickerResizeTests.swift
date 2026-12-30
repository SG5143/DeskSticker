import Cocoa
import Testing

@testable import DeskStickerUI

extension WindowTests {
    @Suite("크기 조절")
    @MainActor struct StickerResizeTests {
        @Test("고정하면 조절 상자가 닫히고 크기 변경 메뉴가 비활성화된다")
        func lockedSize() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add()
            view.editSize()
            #expect(view.box.superview === view)
            #expect(!view.box.isHidden)
            view.lock()
            view.editSize()
            #expect(view.box.isHidden)
            let item = try #require(
                view.optionsMenu()?.items.first { $0.action == #selector(Sticker.editSize) })
            #expect(!item.isEnabled)
        }

        @Test("PNG와 JPEG는 보관한 원본에서 화면에 필요한 크기로 다시 읽는다", arguments: ["png", "jpg"])
        func stillResolution(_ ext: String) async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let url = session.env.root.appendingPathComponent("large.\(ext)")
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 800, bitsPerSample: 8,
                samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            let data = try #require(bitmap.representation(using: ext == "png" ? .png : .jpeg, properties: [:]))
            try data.write(to: url)
            await session.manager.importFiles([url])
            let entry = try #require(session.windows.entries.first)
            let view = try #require(entry.view)
            let panel = try #require(view.window)
            let archived = try Data(contentsOf: URL(fileURLWithPath: entry.record.path))
            #expect(archived == data)
            try FileManager.default.removeItem(at: url)
            #expect(view.originalSize == CGSize(width: 1600, height: 800))
            for width in [156, 400, 100] {
                panel.setContentSize(NSSize(width: width, height: width / 2))
                view.updateResolution()
                let expected = width * Int(panel.backingScaleFactor)
                try await waitFor("목표 너비 \(expected)픽셀") {
                    view.image?.representations.first?.pixelsWide == expected
                }
            }
        }

        @Test("확대와 축소 후 화면 배율에 맞게 WebP를 다시 그린다")
        func webPResolution() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            // 다른 앱 창에 가려지면 애니메이션과 해상도 갱신이 함께 멈춘다
            let view = try session.add(StickerFactory.webP(), displayType: .overlay)
            let panel = try #require(view.window)
            for width in [80, 220, 100] {
                panel.setContentSize(NSSize(width: width, height: width / 2))
                view.updateResolution()
                let expected = width * Int(panel.backingScaleFactor)
                try await waitFor("목표 너비 \(expected)픽셀") {
                    view.image?.representations.first?.pixelsWide == expected
                }
            }
        }
    }
}

extension WindowTests.StickerResizeTests {
    @Test("원래 해상도로 돌아오면 표시 중인 정지 이미지를 유지한다")
    func returnToOriginalSize() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let url = try StickerFactory.png(in: session.env.root)
        let view = try session.add(url)
        let window = try #require(view.window)
        let original = try #require(view.image)
        let size = view.bounds.size
        for _ in 0..<50 {
            window.setContentSize(CGSize(width: 4, height: 4))
            view.updateResolution()
            #expect(view.resizeTask != nil)
            window.setContentSize(size)
            view.updateResolution()
        }
        try await waitFor("크기 변경 종료") { view.resizeTask == nil }
        #expect(view.image === original)
    }

    @Test("프레임 시각은 작은 지연만 보정하고 첫 표시와 긴 지연은 현재 시각을 기준으로 한다")
    func frameDeadline() {
        #expect(Sticker.nextDeadline(now: 10.003, due: 10, delay: 0.1) == 10.1)
        #expect(Sticker.nextDeadline(now: 12, due: 10, delay: 0.1) == 12.1)
        #expect(Sticker.nextDeadline(now: 12, due: 0, delay: 0.1) == 12.1)
    }
}
