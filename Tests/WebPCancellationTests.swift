import Cocoa
import Testing
import os
@testable import DeskStickerUI

extension WindowTests {
    @MainActor
    @Test("연속 크기 변경은 마지막 해상도만 처리하고 정지와 삭제는 대기 요청을 버린다",
          arguments: ["resize", "pause", "stop"])
    static func pendingWebP(_ action: String) async throws {
        _ = NSApplication.shared
        let queue = OperationQueue()
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        let calls = OSAllocatedUnfairLock(initialState: [Int]())
        let source = try StickerFactory.source()
        let frames = WebPFrames(source, queue: queue) { source, index, options in
            calls.withLock { $0.append(index) }
            return CGImageSourceCreateThumbnailAtIndex(source, index, options)
        }
        let pixels = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let first = WebPFrames.Frame(index: 0, pixels: pixels, delay: 0.1)
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 100, height: 50),
                             styleMask: .borderless, backing: .buffered, defer: false)
        let view = Sticker()
        window.contentView = view
        defer { view.stop() }
        view.configure(.webP(frames, CGSize(width: 2048, height: 1024), first, 100), path: "sample.webp")
        view.setPlaybackPause(nil)
        for width in 101...150 {
            view.setFrameSize(CGSize(width: width, height: 50))
            view.updateResolution()
        }
        let expected = Int(150 * window.backingScaleFactor)
        let initial = view.image
        if action == "pause" { view.setPlaybackPause("가려짐") }
        if action == "stop" { view.stop() }
        let queued = queue.operationCount
        queue.isSuspended = false
        if action == "resize" {
            try await waitFor("최종 해상도") { view.image?.representations.first?.pixelsWide == expected }
            view.setPlaybackPause("가려짐")
        }
        try await waitFor("대기열 비움") { queue.operationCount == 0 }
        let decoded = calls.withLock { $0 }
        #expect(queued <= 1)
        if action == "resize" {
            // 다음 프레임 미리 읽기는 크기 변경 요청과 분리해 확인한다.
            #expect(decoded.filter { $0 == 0 }.count == 1)
        } else {
            #expect(decoded.isEmpty)
            #expect(view.image === initial)
        }
    }
}

extension WebPCacheTests {
    @Test("처리 중 취소하면 현재 디코딩이 끝난 뒤 손상 프레임 재시도 없이 최신 요청만 처리한다")
    func replaceRunningDecode() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let calls = OSAllocatedUnfairLock(initialState: [Int]())
        let frames = WebPFrames(try StickerFactory.source(), queue: queue) { source, index, options in
            calls.withLock { $0.append(index) }
            if index == 0 {
                _ = gate.wait(timeout: .now() + 5)
                return nil
            }
            return CGImageSourceCreateThumbnailAtIndex(source, index, options)
        }
        var widths: [Int] = []
        frames.request(0, maxPixel: 156, latestOnly: true) { _ in Issue.record("취소된 요청 완료") }
        try await waitFor("첫 디코딩 시작") { calls.withLock { !$0.isEmpty } }
        for width in 200...300 {
            frames.request(2, maxPixel: width, latestOnly: true) { widths.append($0?.pixels.width ?? 0) }
        }
        #expect(queue.operationCount == 2)
        #expect(queue.operations.contains { !$0.dependencies.isEmpty })
        gate.signal()
        try await waitFor("최신 요청 완료") { !widths.isEmpty }
        #expect(widths == [300])
        #expect(calls.withLock { $0 } == [0, 2])
    }
}
