import Cocoa
import Testing

@testable import DeskSticker

@Suite("창 가림 범위")
struct WindowCoverageTests {
    let sticker = WindowCoverage(number: 10, bounds: CGRect(x: -200, y: 0, width: 216, height: 216), canCover: false)

    @Test("반투명 창과 뒤쪽 창은 제외하고 일부만 덮이면 재생한다")
    func visible() {
        let transparent = WindowCoverage(number: 1, bounds: sticker.bounds, canCover: false)
        let behind = WindowCoverage(number: 2, bounds: sticker.bounds, canCover: true)
        let partial = WindowCoverage(number: 3, bounds: sticker.bounds.offsetBy(dx: 0, dy: -6), canCover: true)
        #expect(!WindowCoverage.covered(10, in: [transparent, partial, sticker, behind]))
        #expect(!WindowCoverage.covered(10, in: [behind]))
    }

    @Test("두 창을 합쳐 완전히 덮은 경우와 틈이 있는 경우를 구분한다")
    func combined() {
        let left = WindowCoverage(number: 1, bounds: sticker.bounds.offsetBy(dx: -108, dy: 0), canCover: true)
        let right = WindowCoverage(number: 2, bounds: sticker.bounds.offsetBy(dx: 108, dy: 0), canCover: true)
        let gap = WindowCoverage(number: 3, bounds: right.bounds.offsetBy(dx: 1, dy: 0), canCover: true)
        #expect(WindowCoverage.covered(10, in: [left, right, sticker]))
        #expect(!WindowCoverage.covered(10, in: [left, gap, sticker]))
    }
}

extension WindowTests {
    @Test("macOS가 보임으로 판단해도 앞 창이 완전히 덮으면 멈추고 다시 보이면 재생한다")
    @MainActor static func coverageFallback() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let view = try session.add(StickerFactory.webP())
        let panel = try #require(view.window)
        let menu = session.menu()
        menu.toggleDebug()
        try await waitFor("재생 시작") { (view.meter?.fps ?? 0) > 0 }
        let target = WindowCoverage(number: panel.windowNumber, bounds: panel.frame, canCover: false)
        let cover = WindowCoverage(number: -1, bounds: panel.frame, canCover: true)
        session.windows.windowSnapshot = { [cover, target] }
        try await waitFor("가림 감지") { view.pauseReason == "가려짐" }
        let paused = view.image
        let items = try #require(menu.status.menu)
        menu.menuNeedsUpdate(items)
        #expect(items.items.contains { $0.title.contains("가려짐 0 FPS") })
        try await Task.sleep(for: .milliseconds(350))
        #expect(view.image === paused)
        session.windows.windowSnapshot = { [target] }
        try await waitFor("다시 재생") { view.pauseReason == nil && view.image !== paused }
    }
}
