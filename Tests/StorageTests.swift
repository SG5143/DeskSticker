import CoreGraphics
import Foundation

@main
struct StorageTests {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let store = StickerStore(root: dir.appendingPathComponent("Library"))
        let src = dir.appendingPathComponent("복심이.webp")
        let bytes = Data([0, 1, 2, 3])
        try bytes.write(to: src)
        let path = try store.archive(src)
        let other = try store.archive(src)
        try fm.removeItem(at: src)
        let copy = try Data(contentsOf: URL(fileURLWithPath: path))
        precondition(copy == bytes && other != path)
        let item = Record(path: path, rect: CGRect(x: -42, y: 81, width: 144, height: 144), locked: true)
        let a = Layout(records: [item], floating: true)
        try store.save(a)
        let bad = Data("broken".utf8)
        try bad.write(to: store.current)
        let b = try store.restore()!
        precondition(
            b.records[0].path == path && b.records[0].rect == item.rect && b.records[0].locked && b.floating)
        try store.save(Layout(records: [], floating: false))
        let old = try store.read(store.previous)
        precondition(old.records.count == 1)
        try store.save(old)
        let undone = try store.read(store.previous)
        precondition(undone.records.isEmpty)
        try bad.write(to: store.current)
        try bad.write(to: store.backup)
        let fallback = try store.restore()!
        precondition(fallback.records.isEmpty)
        for file in [store.current, store.backup, store.previous] { try bad.write(to: file) }
        do {
            _ = try store.restore()
            fatalError("Invalid data accepted")
        } catch {}
        let untouched = try Data(contentsOf: store.current)
        precondition(untouched == bad)
        let partial = StickerStore(root: dir.appendingPathComponent("Partial"))
        try partial.save(a)
        let valid = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item))
        let mixed = try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "floating": true, "records": [valid, NSNull(), ["path": "bad"]],
            ] as [String: Any])
        try mixed.write(to: partial.current)
        try bad.write(to: partial.backup)
        let recovered = try partial.restore()!
        precondition(recovered.records.count == 1 && recovered.records[0].locked && recovered.floating)
        precondition(partial.recoveryMessage != nil)
        let preserved = try fm.contentsOfDirectory(at: partial.root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("damaged-") }.map { try Data(contentsOf: $0) }
        precondition(preserved.contains(mixed) && preserved.contains(bad))
        let repaired = try partial.read(partial.backup)
        precondition(repaired.records.first?.path == path)
        _ = try partial.restore()
        precondition(partial.recoveryMessage == nil)

        let stale = StickerStore(root: dir.appendingPathComponent("Stale"))
        try stale.save(Layout(records: [], floating: false))
        try mixed.write(to: stale.current)
        let rescued = try stale.restore()!
        precondition(rescued.records.first?.path == path)

        let future = Data(#"{"version":2,"stickers":"new format"}"#.utf8)
        try future.write(to: partial.current)
        do {
            _ = try partial.restore()
            fatalError("새 설정 버전 덮어쓰기")
        } catch {}
        let retained = try Data(contentsOf: partial.current)
        precondition(retained == future)

        let invalid = Layout(records: [Record(path: path, rect: .zero, locked: false)], floating: false)
        do {
            try store.save(invalid)
            fatalError("잘못된 크기 저장")
        } catch {}
        let saved = try Data(contentsOf: store.current)
        precondition(saved == bad)

        let empty = StickerStore(root: dir.appendingPathComponent("Empty"))
        try empty.save(a)
        try empty.save(Layout(records: [], floating: false))
        let intentional = try empty.restore()!
        precondition(intentional.records.isEmpty)
        try bad.write(to: empty.current)
        do {
            try empty.save(a)
            fatalError("손상된 파일 덮어쓰기")
        } catch {}
        let original = try Data(contentsOf: empty.current)
        precondition(original == bad)
        print("Storage tests passed")
    }
}
