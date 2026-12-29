import Foundation
import Testing

@testable import DeskStickerUI

final class TestEnvironment {
    let root: URL
    let store: StickerStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = StickerStore(root: root.appendingPathComponent("Library"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var item: Record {
        Record(
            path: root.appendingPathComponent("복심이.webp").path,
            rect: CGRect(x: -42, y: 81, width: 144, height: 144), locked: true)
    }

    var layout: Layout { Layout(records: [item], floating: true) }
    var empty: Layout { Layout(records: [], floating: false) }

    func damagedLayout() throws -> Data {
        let valid = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item))
        return try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "floating": true, "records": [valid, NSNull(), ["path": "bad"]],
            ] as [String: Any])
    }
}
