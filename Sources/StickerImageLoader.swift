import Cocoa
import ImageIO
import UniformTypeIdentifiers

enum StickerImage {
    case webP(WebPFrames, CGSize, WebPFrames.Frame, Int)
    case still(CGImage, CGSize, Int)
    case standard(NSImage, animated: Bool)

    init(data: Data, maxPixel: Int = 312) throws {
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
                let (frames, first) = try WebPFrames.prepare(source, maxPixel: limit)
                self = .webP(frames, CGSize(width: w, height: h), first, limit)
                return
            }
            let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            if png?[kCGImagePropertyAPNGLoopCount] == nil {
                let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
                let size = (5...8).contains(orientation)
                    ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
                let limit = min(maxPixel, max(w, h))
                let pixels = try Self.thumbnail(source, limit: limit)
                self = .still(pixels, size, limit)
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
    private let read: @Sendable (URL) throws -> Data

    init(read: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.read = read
    }

    func initialLayout(root: URL, origin: CGPoint) throws -> (layout: Layout, message: String?) {
        let store = StickerStore(root: root)
        let layout = try store.loadInitialLayout(defaultOrigin: origin)
        return (layout, store.recoveryMessage)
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
            let image = try StickerImage(data: data, maxPixel: maxPixel)
            let path = try root.map { try StickerStore(root: $0).archive(url, data: data) }
            return (path ?? url.path, image)
        }
    }
}
