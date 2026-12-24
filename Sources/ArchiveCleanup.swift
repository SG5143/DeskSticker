import Foundation
import UniformTypeIdentifiers

struct ArchiveCandidate: Hashable {
    let file: URL
    let bytes: Int
    let modified: Date
    let fileID: UInt64
}

struct CleanupResult {
    var moved = 0
    var failed = 0
}

extension StickerStore {
    func unusedImages(displayed: Layout) throws -> [ArchiveCandidate] {
        let fm = FileManager.default
        // 설정을 온전히 읽지 못하면 정리하지 않는다.
        var layouts = [displayed, try read(current), try read(backup)]
        do { layouts.append(try read(previous)) }
        catch CocoaError.fileReadNoSuchFile { }

        var protected = Set<String>()
        for record in layouts.flatMap(\.records) {
            let file = URL(fileURLWithPath: record.path)
            for url in [file, file.resolvingSymlinksInPath()] {
                protected.insert(url.deletingLastPathComponent().lastPathComponent.uppercased())
            }
        }

        // 복구용으로 따로 보존한 설정에 남은 보관 폴더도 보호한다.
        let saved = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let uuid = try Regex("[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}")
        for file in saved where file.lastPathComponent.hasPrefix("damaged-") && file.pathExtension == "json" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: uuid) {
                protected.insert(match.0.uppercased())
            }
        }

        guard fm.fileExists(atPath: images.path) else { return [] }
        func realDirectory(_ url: URL) throws -> Bool {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values.isDirectory == true && values.isSymbolicLink == false
        }
        guard try realDirectory(root), try realDirectory(images) else { return [] }
        var result = [ArchiveCandidate]()
        for folder in try fm.contentsOfDirectory(at: images, includingPropertiesForKeys: nil) {
            // 앱이 만든 UUID 폴더에 이미지 하나만 있는 경우에 한정한다.
            let name = folder.lastPathComponent
            guard UUID(uuidString: name)?.uuidString == name, !protected.contains(name),
                  try realDirectory(folder) else { continue }
            let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            guard files.count == 1, let file = files.first else { continue }
            let info = try file.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey
            ])
            guard info.isRegularFile == true, info.isSymbolicLink == false,
                  info.contentType?.conforms(to: .image) == true,
                  let size = info.fileSize, let date = info.contentModificationDate else { continue }
            let attributes = try fm.attributesOfItem(atPath: file.path)
            guard let id = attributes[.systemFileNumber] as? NSNumber else { continue }
            result.append(ArchiveCandidate(file: file, bytes: size, modified: date, fileID: id.uint64Value))
        }
        return result
    }

    func cleanImages(_ confirmed: Set<ArchiveCandidate>, displayed: Layout,
                     move: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws -> CleanupResult {
        var result = CleanupResult()
        // 확인 창이 열린 사이에 바뀐 파일과 새로 생긴 파일은 제외한다.
        for item in try unusedImages(displayed: displayed) where confirmed.contains(item) {
            do {
                try move(item.file)
                result.moved += 1
                // 폴더가 비어 있을 때만 제거한다.
                _ = rmdir(item.file.deletingLastPathComponent().path)
            } catch { result.failed += 1 }
        }
        return result
    }
}

extension StickerImageLoader {
    func unusedImages(root: URL, displayed: Layout) throws -> [ArchiveCandidate] {
        try StickerStore(root: root).unusedImages(displayed: displayed)
    }

    func cleanImages(_ confirmed: Set<ArchiveCandidate>, root: URL, displayed: Layout) throws -> CleanupResult {
        try StickerStore(root: root).cleanImages(confirmed, displayed: displayed)
    }
}
