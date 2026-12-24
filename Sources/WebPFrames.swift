import Cocoa
import ImageIO
import os

// 요청 순서는 메인 스레드에서 관리하고, 같은 원본의 디코딩 작업은 겹치지 않게 실행
final class WebPFrames: @unchecked Sendable {
    struct Frame {
        let index: Int
        let pixels: CGImage
        let delay: TimeInterval
    }

    // 다른 스티커는 동시에 처리하되 CPU와 메모리 사용량이 급증하지 않도록 제한
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "DeskSticker.WebP"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = min(3, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
        return queue
    }()

    private let queue: OperationQueue
    @MainActor private weak var previous: Operation?

    // 캐시를 읽고 쓸 때만 잠그고 디코딩은 각 작업 큐에서 진행한다.
    private static let cacheLimit = 96 * 1024 * 1024
    private static let cache = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = cacheLimit
        return OSAllocatedUnfairLock(uncheckedState: cache)
    }()

    private final class Entry: NSObject {
        let frame: Frame
        init(_ frame: Frame) { self.frame = frame }
    }

    private let source: CGImageSource
    private let id = UUID().uuidString

    // 같은 이미지의 작업끼리만 캐시 크기와 원본을 순서대로 사용
    private var cachedLimit = 0

    typealias Decoder = (CGImageSource, Int, CFDictionary) -> CGImage?
    private let decode: Decoder
    let count: Int
    init(_ source: CGImageSource, queue: OperationQueue = WebPFrames.workers,
         decode: @escaping Decoder = CGImageSourceCreateThumbnailAtIndex) {
        self.decode = decode
        self.queue = queue
        self.source = source
        count = CGImageSourceGetCount(source)
    }
    deinit { clearCache() }

    private func clearCache() {
        guard cachedLimit > 0, count > 1 else { return }
        for index in 0..<count {
            let name = key(index, cachedLimit)
            Self.cache.withLock { $0.removeObject(forKey: name as NSString) }
        }
    }

    private func key(_ index: Int, _ limit: Int) -> String {
        "\(id)-\(limit)-\(index)"
    }

    // 처음 열 때는 창을 만들기 전에 표시할 그림을 찾는다.
    static func prepare(_ source: CGImageSource, maxPixel: Int,
                        decode: @escaping Decoder = CGImageSourceCreateThumbnailAtIndex) throws -> (WebPFrames, Frame) {
        let frames = WebPFrames(source, decode: decode)
        guard let first = frames.next(from: 0, maxPixel: maxPixel, attempts: frames.count)
        else { throw CocoaError(.fileReadCorruptFile) }
        return (frames, first)
    }

    private func next(from start: Int, maxPixel: Int, attempts: Int) -> Frame? {
        if cachedLimit != maxPixel {
            clearCache()
            cachedLimit = maxPixel
        }
        // 깨진 프레임은 건너뛰고 한 바퀴까지만 확인한다.
        for offset in 0..<attempts {
            let index = (start + offset) % count
            if let frame = autoreleasepool(invoking: { read(index, maxPixel: maxPixel) }) {
                return frame
            }
        }
        return nil
    }

    private static func cachedFrame(_ key: String) -> Frame? {
        cache.withLock { $0.object(forKey: key as NSString)?.frame }
    }

    private func read(_ index: Int, maxPixel: Int) -> Frame? {
        let key = key(index, maxPixel)
        if let frame = Self.cachedFrame(key) { return frame }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
        ]
        guard
            let pixels = decode(
                source, index, options as CFDictionary)
        else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let info = props?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
        let delay =
            info?[kCGImagePropertyWebPUnclampedDelayTime] as? Double
            ?? info?[kCGImagePropertyWebPDelayTime] as? Double ?? 0.1
        let frame = Frame(index: index, pixels: pixels, delay: max(0.01, delay))
        let cost = pixels.bytesPerRow * pixels.height
        if count > 1 && cost <= Self.cacheLimit {
            Self.cache.withLock { $0.setObject(Entry(frame), forKey: key as NSString, cost: cost) }
        }
        return frame
    }

    // 저장된 프레임은 다른 이미지의 처리 순서를 기다리지 않고 전달
    @MainActor
    func request(_ index: Int, maxPixel: Int, advancing: Bool = false,
                 completion: @escaping @MainActor @Sendable (Frame?) -> Void) {
        let key = key(index, maxPixel)
        if let frame = Self.cachedFrame(key) {
            DispatchQueue.main.async { completion(frame) }
            return
        }
        let job = BlockOperation { [weak self] in
            guard let self else { return }
            autoreleasepool {
                // 재생 중에는 이미 보이는 그림을 다시 선택하지 않는다.
                let attempts = advancing ? max(0, self.count - 1) : self.count
                let frame = self.next(from: index, maxPixel: maxPixel, attempts: attempts)
                DispatchQueue.main.async { completion(frame) }
            }
        }
        // 같은 원본을 동시에 읽지 않도록 직전 작업이 끝난 뒤 시작
        if let previous, !previous.isFinished { job.addDependency(previous) }
        previous = job
        queue.addOperation(job)
    }
}
