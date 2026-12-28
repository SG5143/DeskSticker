import Foundation
import UniformTypeIdentifiers

struct ArchiveSummary: Sendable {
    struct Usage: Sendable {
        let count: Int
        let bytes: Int64
    }
    let usage: Usage?
    let previous: Bool

    static func read(root: URL) -> Self {
        let store = StickerStore(root: root)
        return Self(usage: try? measure(store), previous: store.hasPrevious)
    }

    private static func measure(_ store: StickerStore) throws -> Usage {
        let root = store.root
        let fm = FileManager.default
        var count = 0
        var bytes: Int64 = 0
        func directory(_ url: URL) throws -> Bool {
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            return info.isSymbolicLink == false && info.isDirectory == true
        }
        if fm.fileExists(atPath: store.images.path) {
            guard try directory(root), try directory(store.images) else { throw CocoaError(.fileReadUnknown) }
            for folder in try fm.contentsOfDirectory(at: store.images, includingPropertiesForKeys: nil) {
                try Task.checkCancellation()
                guard UUID(uuidString: folder.lastPathComponent) != nil, try directory(folder) else { continue }
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink == false,
                          info.contentType?.conforms(to: .image) == true else { continue }
                    guard let size = info.fileSize else { throw CocoaError(.fileReadUnknown) }
                    count += 1
                    bytes += Int64(size)
                }
            }
        }
        return Usage(count: count, bytes: bytes)
    }
}
