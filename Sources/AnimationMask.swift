import Foundation
import CoreGraphics
import ImageIO

// 한 프레임이라도 색이 있는 곳을 1비트씩 기록한다. 첫 줄은 화면 위쪽이다.
struct AnimationMask: Sendable {
    let width: Int
    let height: Int
    private let rows: [UInt64]
    private var stride: Int { (width + 63) / 64 }

    init?(canvas: CGContext) {
        guard let data = canvas.data else { return nil }
        width = canvas.width
        height = canvas.height
        let words = (width + 63) / 64
        var bits = [UInt64](repeating: 0, count: words * height)
        for y in 0..<height {
            let line = data.advanced(by: y * canvas.bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width where line[4 * x + 3] != 0 {
                bits[y * words + x / 64] |= 1 << (x % 64)
            }
        }
        rows = bits
    }

    func intersects(_ area: CGRect, in frame: CGRect) -> Bool {
        guard !frame.isEmpty else { return true }
        let rect = area.intersection(frame)
        guard !rect.isEmpty else { return false }
        let x0 = max(0, Int(floor((rect.minX - frame.minX) * CGFloat(width) / frame.width)))
        let x1 = min(width, Int(ceil((rect.maxX - frame.minX) * CGFloat(width) / frame.width)))
        let y0 = max(0, Int(floor((rect.minY - frame.minY) * CGFloat(height) / frame.height)))
        let y1 = min(height, Int(ceil((rect.maxY - frame.minY) * CGFloat(height) / frame.height)))
        guard x1 > x0, y1 > y0 else { return false }
        let first = x0 / 64
        let last = (x1 - 1) / 64
        for y in y0..<y1 {
            for word in first...last {
                var bits = rows[y * stride + word]
                if word == first { bits &= UInt64.max << (x0 % 64) }
                if word == last { bits &= UInt64.max >> (63 - (x1 - 1) % 64) }
                if bits != 0 { return true }
            }
        }
        return false
    }
}

// 여러 스티커가 동시에 가려져도 원본은 하나씩 확인한다.
actor AnimationMaskReader {
    static let shared = AnimationMaskReader()

    func read(_ url: URL) -> AnimationMask? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        var canvas: CGContext?
        for index in 0..<count {
            guard !Task.isCancelled else { return nil }
            let success = autoreleasepool { () -> Bool in
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024,
                    kCGImageSourceShouldCache: false
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
                else { return false }
                if canvas == nil {
                    let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                    canvas = CGContext(data: nil, width: image.width, height: image.height,
                                       bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format)
                }
                guard let canvas, image.width == canvas.width, image.height == canvas.height else { return false }
                // 이전 그림을 지우지 않고 겹쳐서 움직이는 범위를 모두 남긴다.
                canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard success else { return nil }
        }
        return canvas.flatMap(AnimationMask.init)
    }
}
