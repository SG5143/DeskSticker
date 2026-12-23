import Cocoa
import ImageIO

final class WebPFrames {
    struct Frame {
        let pixels: CGImage
        let delay: TimeInterval
    }
    private static let queue = DispatchQueue(label: "DeskSticker.WebP", qos: .userInitiated)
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
    // 캐시된 프레임의 해상도는 디코딩 전용 직렬 큐에서만 읽고 변경
    private var cachedLimit = 0
    let count: Int
    init(_ source: CGImageSource) {
        self.source = source
        count = CGImageSourceGetCount(source)
    }
    deinit { clearCache() }

    private func clearCache() {
        for index in 0..<count {
            Self.cache.removeObject(forKey: "\(id)-\(index)" as NSString)
        }
    }

    func request(_ index: Int, maxPixel: Int, completion: @escaping (Frame) -> Void) {
        Self.queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool {
                if self.cachedLimit != maxPixel {
                    if self.cachedLimit != 0 { self.clearCache() }
                    self.cachedLimit = maxPixel
                }
                let key = "\(self.id)-\(index)" as NSString
                if let entry = Self.cache.object(forKey: key) {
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
                    Self.cache.setObject(Entry(frame), forKey: key, cost: cost)
                }
                DispatchQueue.main.async { completion(frame) }
            }
        }
    }

}
