import Foundation
import Testing

@testable import DeskStickerUI

@Suite("스티커 보관")
struct StorageTests {
    let env: TestEnvironment
    init() throws { env = try TestEnvironment() }

    @Test("같은 이름의 사본을 구분하고 원본을 삭제해도 이미지를 보관한다")
    func archive() throws {
        let file = URL(fileURLWithPath: env.item.path)
        let bytes = Data([0, 1, 2, 3])
        try bytes.write(to: file)
        let first = try env.store.archive(file)
        let second = try env.store.archive(file)
        try FileManager.default.removeItem(at: file)
        #expect(first != second)
        for path in [first, second] {
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == bytes)
        }
    }

    @Test("직전 설정을 복구하면 복구 전 목록도 남는다")
    func undo() throws {
        let store = env.store
        try store.save(env.layout)
        try store.save(env.empty)
        let previous = try store.read(store.previous)
        #expect(previous.records.count == 1)
        try store.save(previous)
        #expect(try store.read(store.previous).records.isEmpty)
    }

    @Test("직전 설정이 없으면 자동 저장으로 새로 만들지 않는다")
    func automaticSave() throws {
        let store = env.store
        try store.save(env.layout)
        var moved = env.layout
        moved.records[0].rect.origin.x += 50
        try store.save(moved, reason: .automatic)
        #expect(!store.hasPrevious)
        #expect(try store.read(store.backup).records.first?.rect == moved.records[0].rect)
    }

    @Test("크기가 잘못된 설정은 저장하지 않는다")
    func invalidSize() throws {
        let store = env.store
        try store.save(env.layout)
        var invalid = env.layout
        invalid.records[0].rect = .zero
        #expect(throws: (any Error).self) { try store.save(invalid) }
        #expect(try store.read(store.current).records.first?.rect == env.item.rect)
    }

    @Test("재연결을 반복해도 경로 외의 설정과 원본은 유지한다")
    func reconnectPath() throws {
        var original = env.item
        original.displayType = .overlay
        original.preferred = PreferredPlacement(displayID: "external", frame: original.rect)
        var copy = original
        for name in ["first.png", "second.png"] {
            let path = env.root.appendingPathComponent(name).path
            copy = copy.replacingPath(with: path)
            #expect(copy.path == path)
            #expect(copy.rect == original.rect)
            #expect(copy.locked == original.locked)
            #expect(copy.displayType == .overlay)
            #expect(copy.preferred?.displayID == "external")
            #expect(copy.preferred?.frame == original.rect)
            #expect(original.path == env.item.path)
        }
    }
}
