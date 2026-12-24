import Cocoa
import Testing

@testable import DeskSticker

extension WindowTests {
    @Suite("디버그 모드")
    @MainActor struct DebugModeTests {
        @Test("다음 프레임을 읽지 못하면 실패로 표시하고 실제 재생이 재개되면 해제한다")
        func decodingFailure() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let source = try StickerFactory.source()
            let (frames, first) = try WebPFrames.prepare(source, maxPixel: 80) { source, index, options in
                let limit = (options as NSDictionary)[kCGImageSourceThumbnailMaxPixelSize] as? Int ?? 0
                guard index == 0 || limit >= 300 else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, index, options)
            }
            let record = Record(path: try StickerFactory.webP().path, rect: session.rect, locked: false)
            let size = CGSize(width: 2048, height: 1024)
            session.windows.insert(record, image: .webP(frames, size, first, 80))
            let view = try #require(session.windows.entries.first?.view)
            let panel = try #require(view.window)
            try await waitFor("디코딩 중단") { view.decodingFailed }
            let menu = session.menu()
            menu.toggleDebug()
            func shows(_ text: String) -> Bool {
                menu.status.menu?.items.contains { $0.title.contains(text) } == true
            }
            #expect(shows("디코딩 실패 0 FPS"))
            #expect(!shows("재생 중"))
            panel.setContentSize(CGSize(width: 320, height: 160))
            view.updateResolution()
            try await waitFor("재생 표시 복구") { !view.decodingFailed && shows("재생 중") }
            #expect(!shows("디코딩 실패"))
        }

        @Test("가려진 WebP는 메뉴에 0 FPS로 표시된다")
        func hiddenFPS() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.webP())
            let menu = session.menu()
            #expect(view.meter == nil)
            menu.toggleDebug()
            try await waitFor("WebP 측정 시작") { (view.meter?.fps ?? 0) > 0 }
            let cover = try session.cover(view)
            defer { cover.orderOut(nil) }
            try await waitFor("WebP 정지") { view.meter?.fps == 0 && view.pauseReason == "가려짐" }
            let items = try #require(menu.status.menu?.items)
            #expect(items.contains { $0.title.contains("가려짐") && $0.title.hasSuffix(" 0 FPS") })
            menu.toggleDebug()
            #expect(view.meter == nil)
        }

        @Test("GIF 프레임을 측정하고 모드를 끄면 측정을 중단한다")
        func gifFPS() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.gif(in: session.env.root))
            let menu = session.menu()
            menu.toggleDebug()
            try await waitFor("GIF 측정 시작") { (view.meter?.fps ?? 0) > 0 }
            let cover = try session.cover(view)
            defer { cover.orderOut(nil) }
            try await waitFor("GIF 정지") { view.meter?.fps == 0 && !view.animates }
            menu.toggleDebug()
            #expect(view.meter == nil)
        }

        @Test("WebP 스티커 네 개를 동시에 재생한다")
        func fourStickers() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let file = try StickerFactory.webP()
            let views = try (0..<4).map { _ in try session.add(file) }
            session.menu().toggleDebug()
            try await waitFor("모든 스티커 재생") {
                views.allSatisfy { ($0.meter?.fps ?? 0) > 0 }
            }
        }
    }
}
