import Cocoa
import ImageIO
import UniformTypeIdentifiers

enum StickerImage {
    case webP(WebPFrames, CGSize)
    case standard(NSImage, animated: Bool)

    init(data: Data) throws {
        if let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.webP.identifier
        {
            guard CGImageSourceGetCount(source) > 0,
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
            else { throw CocoaError(.fileReadCorruptFile) }
            self = .webP(WebPFrames(source), CGSize(width: w, height: h))
            return
        }
        guard let image = NSImage(data: data), image.isValid else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let animated = image.representations.contains {
            (($0 as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int ?? 1) > 1
        }
        self = .standard(image, animated: animated)
    }

}

// 큰 파일이 한꺼번에 메모리에 올라오지 않도록 하나씩 읽는다.
actor StickerImageLoader {
    static let shared = StickerImageLoader()
    private let read: @Sendable (URL) throws -> Data

    init(read: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.read = read
    }

    func initialLayout(store: StickerStore, origin: CGPoint) throws -> Layout {
        try store.loadInitialLayout(defaultOrigin: origin)
    }

    func load(_ url: URL, archiveIn root: URL? = nil) throws -> (path: String, image: StickerImage) {
        try autoreleasepool {
            let data = try read(url)
            let image = try StickerImage(data: data)
            let path = try root.map { try StickerStore(root: $0).archive(url, data: data) }
            return (path ?? url.path, image)
        }
    }
}
