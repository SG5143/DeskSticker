import Cocoa
import Testing

@testable import DeskStickerUI

extension WindowTests {
    @Suite("애니메이션 절전")
    @MainActor struct PlaybackTests {
        @Test("완전히 가리면 멈추고 일부가 보이면 재생한다")
        func occlusion() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(StickerFactory.webP(), displayType: .overlay)
            let panel = try #require(view.window)
            try await waitFor("WebP 시작") { view.image != nil && view.pauseReason == nil }
            let cover = try session.cover(view)
            defer { cover.orderOut(nil) }
            try await waitFor("완전히 가림") {
                !panel.occlusionState.contains(.visible) && view.pauseReason == "가려짐"
            }
            let paused = view.image
            try await Task.sleep(for: .milliseconds(450))
            #expect(view.image === paused)
            cover.setFrameOrigin(NSPoint(x: panel.frame.midX, y: panel.frame.minY))
            try await waitFor("일부 표시 후 재생") { view.image !== paused && view.pauseReason == nil }
        }

        @Test("GIF가 가려져도 다른 WebP는 재생한다")
        func independentPlayback() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let webp = try session.add(StickerFactory.webP(), displayType: .overlay)
            let gif = try session.add(StickerFactory.gif(in: session.env.root), displayType: .overlay)
            try await waitFor("GIF 시작") { gif.animates }
            let cover = try session.cover(gif)
            defer { cover.orderOut(nil) }
            try await waitFor("GIF 정지") { !gif.animates }
            let frame = webp.image
            try await waitFor("WebP 계속 재생") { webp.image !== frame }
            cover.orderOut(nil)
            try await waitFor("GIF 재개") { gif.animates }
        }

        @Test("화면 절전과 잠금이 모두 풀려야 재생한다")
        func sleepAndLock() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let webp = try session.add(StickerFactory.webP(), displayType: .overlay)
            let gif = try session.add(StickerFactory.gif(in: session.env.root), displayType: .overlay)
            try await waitFor("재생 시작") { gif.animates && webp.image != nil }
            func send(_ name: Notification.Name) {
                session.windows.environmentChanged(Notification(name: name))
            }
            send(NSWorkspace.screensDidSleepNotification)
            send(Notification.Name("com.apple.screenIsLocked"))
            send(NSWorkspace.screensDidWakeNotification)
            let paused = webp.image
            try await Task.sleep(for: .milliseconds(450))
            #expect(webp.image === paused)
            #expect(!gif.animates)
            #expect(webp.pauseReason == "화면 잠금")
            send(Notification.Name("com.apple.screenIsUnlocked"))
            try await waitFor("잠금 해제 후 재생") { webp.image !== paused && gif.animates }
        }
    }
}
