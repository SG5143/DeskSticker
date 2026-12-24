import Cocoa
import Testing

@testable import DeskSticker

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

        @Test("확대와 축소 후 화면 배율에 맞게 WebP를 다시 그린다")
        func webPResolution() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.webP())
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
