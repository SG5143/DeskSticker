import Foundation
import CoreGraphics

struct Record: Codable {
    let path: String
    var rect: CGRect
    var locked: Bool
}

struct Layout: Codable {
    var version = 1
    var records: [Record]
    var floating: Bool
}

final class StickerStore {
    let root: URL
    private let fm = FileManager.default
    init(root: URL = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
        .appendingPathComponent("DeskSticker")) { self.root = root }

    var images: URL { root.appendingPathComponent("Images") }
    var current: URL { root.appendingPathComponent("settings.json") }
    var backup: URL { root.appendingPathComponent("backup.json") }
    var previous: URL { root.appendingPathComponent("previous.json") }
    var hasPrevious: Bool { fm.fileExists(atPath:previous.path) }

    func archive(_ source: URL) throws -> String {
        let folder = images.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:folder, withIntermediateDirectories:true)
        let target = folder.appendingPathComponent(source.lastPathComponent)
        try Data(contentsOf:source).write(to:target, options:.atomic)
        return target.path
    }

    func read(_ file: URL) throws -> Layout {
        let layout = try JSONDecoder().decode(Layout.self, from:Data(contentsOf:file))
        guard layout.version == 1 else { throw CocoaError(.coderReadCorrupt, userInfo:["version":layout.version]) }
        for item in layout.records {
            guard item.path.hasPrefix("/"), item.rect.width > 0, item.rect.height > 0,
                  item.rect.width <= 8192, item.rect.height <= 8192 else { throw CocoaError(.fileReadCorruptFile) }
        }
        return layout
    }

    func restore() throws -> Layout? {
        let files = [current,backup,previous]
        guard files.contains(where:{ fm.fileExists(atPath:$0.path) }) else { return nil }
        for file in files where fm.fileExists(atPath:file.path) {
            let layout: Layout
            do { layout = try read(file) }
            catch {
                if (error as NSError).userInfo["version"] != nil { throw error }
                continue
            }
            if file != current {
                if fm.fileExists(atPath:current.path) {
                    try fm.copyItem(at:current,to:root.appendingPathComponent("damaged-\(UUID()).json"))
                }
                try Data(contentsOf:file).write(to:current,options:.atomic)
            }
            try save(layout)
            return layout
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    func save(_ layout: Layout) throws {
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(layout)
        if fm.fileExists(atPath:current.path) {
            let old = try encoder.encode(read(current))
            if old != data { try old.write(to:previous,options:.atomic) }
        }
        if (try? Data(contentsOf:current)) != data { try data.write(to:current,options:.atomic) }
        if (try? Data(contentsOf:backup)) != data { try data.write(to:backup,options:.atomic) }
    }
}
