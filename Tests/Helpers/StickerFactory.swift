import Cocoa
import Testing

@testable import DeskStickerUI

enum StickerFactory {
    static func webP() throws -> URL {
        try #require(Bundle.module.url(forResource: "moving-oval", withExtension: "webp"))
    }

    static func source() throws -> CGImageSource {
        let url = try webP()
        return try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    }

    static func png(in root: URL) throws -> URL {
        let url = root.appendingPathComponent("test.png")
        let data = try #require(
            NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                NSColor.blue.setFill()
                rect.fill()
                return true
            }.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    static func gif(in root: URL) throws -> URL {
        let file = root.appendingPathComponent("test.gif")
        let source = try source()
        let gif = try #require(
            CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, 2, nil))
        CGImageDestinationSetProperties(
            gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0...1 {
            let frame = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            CGImageDestinationAddImage(gif, frame, nil)
        }
        try #require(CGImageDestinationFinalize(gif))
        return file
    }
}
