import Foundation
import CoreGraphics

@main
struct StorageTests {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir) }
        let store = StickerStore(root:dir.appendingPathComponent("Library"))
        let src = dir.appendingPathComponent("복심이.webp")
        let bytes = Data([0,1,2,3])
        try bytes.write(to:src)
        let path = try store.archive(src)
        let other = try store.archive(src)
        try fm.removeItem(at:src)
        let copy = try Data(contentsOf:URL(fileURLWithPath:path))
        precondition(copy == bytes && other != path)
        let item = Record(path:path,rect:CGRect(x:-42,y:81,width:144,height:144),locked:true)
        let a = Layout(records:[item],floating:true)
        try store.save(a)
        let bad = Data("broken".utf8)
        try bad.write(to:store.current)
        let b = try store.restore()!
        precondition(b.records[0].path == path && b.records[0].rect == item.rect && b.records[0].locked && b.floating)
        try store.save(Layout(records:[],floating:false))
        let old = try store.read(store.previous)
        precondition(old.records.count == 1)
        try store.save(old)
        let undone = try store.read(store.previous)
        precondition(undone.records.isEmpty)
        try bad.write(to:store.current)
        try bad.write(to:store.backup)
        let fallback = try store.restore()!
        precondition(fallback.records.isEmpty)
        for file in [store.current,store.backup,store.previous] { try bad.write(to:file) }
        do { _ = try store.restore(); fatalError("Invalid data accepted") } catch {}
        let untouched = try Data(contentsOf:store.current)
        precondition(untouched == bad)
        print("Storage tests passed")
    }
}
