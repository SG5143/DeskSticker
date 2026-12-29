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
