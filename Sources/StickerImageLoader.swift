import Cocoa
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum StickerImage {
    case webP(WebPFrames, CGSize, WebPFrames.Frame, Int)
    case still(CGImage, CGSize, Int)
    case standard(NSImage, animated: Bool)

    init(data: Data, maxPixel: Int = 312,
         webPSource: (CGImageSource) -> WebPFrames.Source = WebPFrames.Source.init) throws {
        if let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?,
            type == UTType.webP.identifier || (CGImageSourceGetCount(source) == 1
                && type != UTType.pdf.identifier && type != UTType.svg.identifier)
        {
            guard CGImageSourceGetCount(source) > 0,
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
            else { throw CocoaError(.fileReadCorruptFile) }
            if type == UTType.webP.identifier {
                let limit = min(maxPixel, max(w, h))
                let (frames, first) = try WebPFrames.prepare(webPSource(source), maxPixel: limit)
                self = .webP(frames, CGSize(width: w, height: h), first, limit)
                return
            }
            if let still = try Self.stillThumbnail(source, props: props, width: w, height: h, maxPixel: maxPixel) {
                self = .still(still.pixels, still.size, still.limit)
                return
            }
        }
        guard let image = NSImage(data: data), image.isValid else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let animated = image.representations.contains {
            (($0 as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int ?? 1) > 1
        }
        self = .standard(image, animated: animated)
    }

    static func stillThumbnail(_ source: CGImageSource, props: [CFString: Any], width: Int, height: Int,
                               maxPixel: Int) throws -> StickerImageLoader.Still? {
        let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        guard png?[kCGImagePropertyAPNGLoopCount] == nil else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        let size = (5...8).contains(orientation)
            ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let limit = min(maxPixel, max(width, height))
        return .init(pixels: try thumbnail(source, limit: limit), size: size, limit: limit)
    }

    static func thumbnail(_ source: CGImageSource, limit: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}

// 큰 파일이 한꺼번에 메모리에 올라오지 않도록 하나씩 읽는다.
actor StickerImageLoader {
    static let shared = StickerImageLoader()
    // 다른 경로의 사본도 식별하되 마지막 스티커가 사라진 원본은 붙잡지 않는다.
    private let sources = NSMapTable<NSData, WebPFrames.Source>.strongToWeakObjects()
    private let read: @Sendable (URL) throws -> Data

    init(read: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.read = read
    }

    // 복구 시 추가로 읽는 한 장만 제한한다. 애니메이션과 대형 원본은 일반 로더에서 처리한다.
    struct Still: Sendable {
        let pixels: CGImage
        let size: CGSize
        let limit: Int
    }

    nonisolated static func prefetchStill(_ url: URL, maxPixel: Int) async -> Still? {
        guard !Task.isCancelled, maxPixel > 0, maxPixel <= 2048,
              ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) else { return nil }
        return autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                let type = CGImageSourceGetType(source) as String?,
                type == UTType.png.identifier || type == UTType.jpeg.identifier,
                CGImageSourceGetCount(source) == 1,
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int,
                w > 0, h > 0, w <= 3072 * 2048 / h,
                props[kCGImagePropertyDepth] as? Int == 8,
                !Task.isCancelled else { return nil }
            return try? StickerImage.stillThumbnail(source, props: props, width: w, height: h, maxPixel: maxPixel)
        }
    }

    func resize(_ url: URL, limit: Int) throws -> CGImage {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            return try StickerImage.thumbnail(source, limit: limit)
        }
    }

    func load(_ url: URL, archiveIn root: URL? = nil, maxPixel: Int = 312) throws -> sending (path: String, image: StickerImage) {
        try autoreleasepool {
            let data = try read(url)
            let image = try StickerImage(data: data, maxPixel: maxPixel) { source in
                let key = Data(SHA256.hash(data: data)) as NSData
                if let existing = sources.object(forKey: key) { return existing }
                let shared = WebPFrames.Source(source)
                sources.setObject(shared, forKey: key)
                return shared
            }
            let path = try root.map { try StickerStore(root: $0).archive(url, data: data) }
            return (path ?? url.path, image)
        }
    }
}
