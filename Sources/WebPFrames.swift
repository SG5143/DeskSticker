import Cocoa
import ImageIO

// 요청 순서는 메인 스레드에서 관리하고, 같은 원본의 디코딩 작업은 겹치지 않게 실행
final class WebPFrames: @unchecked Sendable {
    struct Frame {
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

    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private final class Entry: NSObject {
        let frame: Frame
        init(_ frame: Frame) { self.frame = frame }
    }

    private let source: CGImageSource
    private let id = UUID().uuidString

    // 같은 이미지의 작업끼리만 캐시 크기와 원본을 순서대로 사용
    private var cachedLimit = 0

    let count: Int
    init(_ source: CGImageSource, queue: OperationQueue = WebPFrames.workers) {
        self.queue = queue
        self.source = source
        count = CGImageSourceGetCount(source)
    }
    deinit { clearCache() }

    private func clearCache() {
        guard cachedLimit > 0, count > 1 else { return }
        for index in 0..<count {
            Self.cache.removeObject(forKey: key(index, cachedLimit) as NSString)
        }
    }

    private func key(_ index: Int, _ limit: Int) -> String {
        "\(id)-\(limit)-\(index)"
    }

    // 저장된 프레임은 다른 이미지의 처리 순서를 기다리지 않고 전달
    @MainActor
    func request(_ index: Int, maxPixel: Int, completion: @escaping @MainActor @Sendable (Frame) -> Void) {
        let key = key(index, maxPixel)
        if let entry = Self.cache.object(forKey: key as NSString) {
            DispatchQueue.main.async { completion(entry.frame) }
            return
        }
        let job = BlockOperation { [weak self] in
            guard let self else { return }
            autoreleasepool {
                if self.cachedLimit != maxPixel {
                    if self.cachedLimit != 0 { self.clearCache() }
                    self.cachedLimit = maxPixel
                }
                if let entry = Self.cache.object(forKey: key as NSString) {
                    DispatchQueue.main.async { completion(entry.frame) }
                    return
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceShouldCache: false,
                ]
                guard
                    let pixels = CGImageSourceCreateThumbnailAtIndex(
                        self.source, index, options as CFDictionary)
                else { return }
                let props = CGImageSourceCopyPropertiesAtIndex(self.source, index, nil) as? [CFString: Any]
                let info = props?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
                let delay =
                    info?[kCGImagePropertyWebPUnclampedDelayTime] as? Double
                    ?? info?[kCGImagePropertyWebPDelayTime] as? Double ?? 0.1
                let frame = Frame(pixels: pixels, delay: max(0.01, delay))
                let cost = pixels.bytesPerRow * pixels.height
                if self.count > 1 && cost <= Self.cache.totalCostLimit {
                    Self.cache.setObject(Entry(frame), forKey: key as NSString, cost: cost)
                }
                DispatchQueue.main.async { completion(frame) }
            }
        }
        // 같은 원본을 동시에 읽지 않도록 직전 작업이 끝난 뒤 시작
        if let previous, !previous.isFinished { job.addDependency(previous) }
        previous = job
        queue.addOperation(job)
    }
}
