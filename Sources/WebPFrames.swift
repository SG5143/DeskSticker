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

    // 큐에는 실행 전 작업 하나만 두고, 실행 직전에 최신 재생 요청을 가져온다.
    private struct Playback {
        var scheduled = false
        var pending: (@Sendable (WebPFrames, Int) -> Void)?
        var revision = 0
    }
    private let playback = OSAllocatedUnfairLock(initialState: Playback())

    @MainActor
    func cancelPlayback() {
        playback.withLock {
            $0.revision += 1
            $0.pending = nil
        }
    }

    // 캐시를 읽고 쓸 때만 잠그고 디코딩은 각 작업 큐에서 진행한다.
    private static let cacheLimit = 96 * 1024 * 1024
    private static let cache = {
        let cache = NSCache<CacheKey, Entry>()
        cache.totalCostLimit = cacheLimit
        return OSAllocatedUnfairLock(uncheckedState: cache)
    }()

    // 객체 자체를 키로 사용해 같은 프레임을 다시 등록해도 이전 키와 구별한다.
    fileprivate final class CacheKey: NSObject, Sendable {
        let limit: Int
        init(_ limit: Int) { self.limit = limit }
    }

    fileprivate final class KeyIndex {
        var users = 0
        let keys = OSAllocatedUnfairLock(initialState: [Int: CacheKey]())
    }

    private final class Entry: NSObject {
        let frame: Frame
        let key: CacheKey
        weak var owner: KeyIndex?

        init(_ frame: Frame, key: CacheKey, owner: KeyIndex) {
            self.frame = frame
            self.key = key
            self.owner = owner
        }

        deinit {
            // NSCache가 자동으로 비운 항목만 정리하고 같은 위치의 새 등록은 보존한다.
            owner?.keys.withLock { [key, index = frame.index] keys in
                if keys[index] === key { keys[index] = nil }
            }
        }
    }

    // 원본의 디코딩만 직렬화한다. 재생 요청과 취소 상태는 스티커별로 유지한다.
    final class Source {
        fileprivate let image: CGImageSource
        fileprivate let lock = NSLock()
        fileprivate let count: Int
        fileprivate var sizes: [Int: KeyIndex] = [:]

        init(_ image: CGImageSource) {
            self.image = image
            count = CGImageSourceGetCount(image)
        }
    }

    private let source: Source
    // sizes, users, registry는 공유 캐시 잠금 안에서만 변경한다.
    private var registry = KeyIndex()
    private var cachedLimit = 0

    typealias Decoder = (CGImageSource, Int, CFDictionary) -> CGImage?
    private let decode: Decoder
    let count: Int
    convenience init(_ source: CGImageSource, queue: OperationQueue = WebPFrames.workers,
         decode: @escaping Decoder = CGImageSourceCreateThumbnailAtIndex) {
        self.init(Source(source), queue: queue, decode: decode)
    }

    private init(_ source: Source, queue: OperationQueue, decode: @escaping Decoder) {
        self.decode = decode
        self.queue = queue
        self.source = source
        count = source.count
    }
    deinit { switchCache(to: 0) }

    private func switchCache(to limit: Int) {
        guard cachedLimit != limit else { return }
        let removed: [Int: CacheKey] = Self.cache.withLock { _ in
            var removed: [Int: CacheKey] = [:]
            if cachedLimit > 0 {
                registry.users -= 1
                if registry.users == 0 {
                    source.sizes[cachedLimit] = nil
                    removed = registry.keys.withLock { $0 }
                }
            }
            cachedLimit = limit
            if limit > 0 {
                registry = source.sizes[limit] ?? KeyIndex()
                source.sizes[limit] = registry
                registry.users += 1
            }
            return removed
        }
        // 긴 애니메이션을 정리하는 동안 다른 스티커의 캐시 접근을 오래 막지 않는다.
        let keys = Array(removed.values)
        for start in stride(from: 0, to: keys.count, by: 64) {
            let batch = keys[start...].prefix(64)
            Self.cache.withLock { cache in
                for key in batch { cache.removeObject(forKey: key) }
            }
        }
    }

    #if DEBUG
    var trackedFrameCount: Int {
        Self.cache.withLock { _ in registry.keys.withLock { $0.count } }
    }

    // 메모리 압력을 만들지 않고 NSCache에서 항목이 제거되는 상황을 재현한다.
    func evictForTesting(_ index: Int) {
        Self.cache.withLock { cache in
            if let key = registry.keys.withLock({ $0[index] }) { cache.removeObject(forKey: key) }
        }
    }
    #endif

    // 처음 열 때는 창을 만들기 전에 표시할 그림을 찾는다.
    static func prepare(_ source: CGImageSource, maxPixel: Int,
                        decode: @escaping Decoder = CGImageSourceCreateThumbnailAtIndex) throws -> (WebPFrames, Frame) {
        try prepare(Source(source), maxPixel: maxPixel, decode: decode)
    }

    static func prepare(_ source: Source, maxPixel: Int,
                        decode: @escaping Decoder = CGImageSourceCreateThumbnailAtIndex) throws -> (WebPFrames, Frame) {
        let frames = WebPFrames(source, queue: workers, decode: decode)
        guard let first = frames.next(from: 0, maxPixel: maxPixel, attempts: frames.count)
        else { throw CocoaError(.fileReadCorruptFile) }
        return (frames, first)
    }

    private func next(from start: Int, maxPixel: Int, attempts: Int,
                      cancelled: () -> Bool = { false }) -> Frame? {
        source.lock.lock()
        defer { source.lock.unlock() }
        guard !cancelled() else { return nil }
        switchCache(to: maxPixel)
        // 깨진 프레임은 건너뛰고 한 바퀴까지만 확인한다.
        for offset in 0..<attempts {
            guard !cancelled() else { return nil }
            let index = (start + offset) % count
            if let frame = autoreleasepool(invoking: { read(index, maxPixel: maxPixel) }) {
                return frame
            }
        }
        return nil
    }

    private func cachedFrame(_ index: Int, _ limit: Int) -> Frame? {
        Self.cache.withLock { cache in
            guard let key = registry.keys.withLock({ $0[index] }), key.limit == limit else { return nil }
            return cache.object(forKey: key)?.frame
        }
    }

    private func read(_ index: Int, maxPixel: Int) -> Frame? {
        if let frame = cachedFrame(index, maxPixel) { return frame }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
        ]
        guard
            let pixels = decode(
                source.image, index, options as CFDictionary)
        else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source.image, index, nil) as? [CFString: Any]
        let info = props?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
        let delay =
            info?[kCGImagePropertyWebPUnclampedDelayTime] as? Double
            ?? info?[kCGImagePropertyWebPDelayTime] as? Double ?? 0.1
        let frame = Frame(index: index, pixels: pixels, delay: max(0.01, delay))
        let cost = pixels.bytesPerRow * pixels.height
        if count > 1 && cost <= Self.cacheLimit {
            let key = CacheKey(maxPixel)
            Self.cache.withLock { cache in
                registry.keys.withLock { $0[index] = key }
                cache.setObject(Entry(frame, key: key, owner: registry), forKey: key, cost: cost)
            }
        }
        return frame
    }

    // 일반 요청은 모두 처리하고, 재생 중에는 아직 시작하지 않은 요청을 교체한다.
    @MainActor
    func request(_ index: Int, maxPixel: Int, advancing: Bool = false, latestOnly: Bool = false,
                 completion: @escaping @MainActor @Sendable (Frame?) -> Void) {
        if let frame = cachedFrame(index, maxPixel) {
            if latestOnly { cancelPlayback() }
            DispatchQueue.main.async { completion(frame) }
            return
        }
        let attempts = advancing ? max(0, count - 1) : count
        let decode: @Sendable (WebPFrames, Int) -> Void = { frames, revision in
            func cancelled() -> Bool {
                latestOnly && frames.playback.withLock { $0.revision != revision }
            }
            guard !cancelled() else { return }
            let frame = frames.next(from: index, maxPixel: maxPixel, attempts: attempts, cancelled: cancelled)
            guard !cancelled() else { return }
            DispatchQueue.main.async { completion(frame) }
        }
        if !latestOnly {
            enqueue(BlockOperation { [weak self] in
                if let self { autoreleasepool { decode(self, 0) } }
            })
            return
        }
        let schedule = playback.withLock { state in
            state.revision += 1
            state.pending = decode
            guard !state.scheduled else { return false }
            state.scheduled = true
            return true
        }
        guard schedule else { return }
        let job = BlockOperation { [weak self] in
            guard let self else { return }
            let (work, revision) = self.playback.withLock { state in
                state.scheduled = false
                defer { state.pending = nil }
                return (state.pending, state.revision)
            }
            autoreleasepool { work?(self, revision) }
        }
        enqueue(job)
    }

    @MainActor
    private func enqueue(_ job: Operation) {
        // 같은 원본을 동시에 읽지 않도록 직전 작업이 끝난 뒤 시작
        if let previous, !previous.isFinished { job.addDependency(previous) }
        previous = job
        queue.addOperation(job)
    }
}
