import Foundation
import Testing

@testable import DeskStickerUI

@Suite("보관 이미지 정리")
struct ArchiveCleanupTests {
    let env: TestEnvironment
    var store: StickerStore { env.store }

    init() throws {
        env = try TestEnvironment()
        try env.store.save(env.empty)
    }

    func copy() throws -> Record {
        let path = try store.archive(StickerFactory.webP())
        return Record(path: path, rect: env.item.rect, locked: false)
    }

    @Test("현재 목록, 백업, 직전 설정과 화면에서 사용하는 이미지 모두 보호")
    func references() throws {
        let items = try (0..<5).map { _ in try copy() }
        for (file, record) in zip([store.current, store.backup, store.previous], items) {
            try JSONEncoder().encode(Layout(records: [record], floating: false)).write(to: file)
        }
        let visible = Layout(records: [items[3]], floating: true)
        let found = try store.unusedImages(displayed: visible)
        let expected = URL(fileURLWithPath: items[4].path).resolvingSymlinksInPath()
        #expect(found.map { $0.file.resolvingSymlinksInPath() } == [expected])
        #expect(found.first?.bytes == (try? Data(contentsOf: StickerFactory.webP()).count))
    }

    @Test("삭제 후 직전 설정이 바뀌어야 정리하고 원본은 보존")
    func afterDeletion() throws {
        let item = try copy()
        try store.save(Layout(records: [item], floating: false))
        try store.save(env.empty)
        #expect(try store.unusedImages(displayed: env.empty).isEmpty)
        try store.save(Layout(records: [], floating: true))
        let found = try store.unusedImages(displayed: env.empty)
        let destination = env.root.appendingPathComponent("moved.webp")
        let result = try store.cleanImages(Set(found), displayed: env.empty) {
            try FileManager.default.moveItem(at: $0, to: destination)
        }
        #expect(result.moved == 1)
        #expect(!FileManager.default.fileExists(atPath: URL(fileURLWithPath: item.path).deletingLastPathComponent().path))
        #expect(try Data(contentsOf: destination) == Data(contentsOf: StickerFactory.webP()))
    }

    @Test("확인 후 다시 사용하거나 새로 추가된 파일은 제외")
    func recheck() throws {
        let item = try copy()
        let found = try store.unusedImages(displayed: env.empty)
        try store.save(Layout(records: [item], floating: false))
        _ = try copy()
        let result = try store.cleanImages(Set(found), displayed: env.empty) { _ in Issue.record("이동하면 안 됨") }
        #expect(result.moved == 0)
    }

    @Test("확인 후 교체된 파일은 제외하고 휴지통 이동 실패는 별도로 집계")
    func changedAndFailed() throws {
        let replaced = try copy()
        let retained = try copy()
        let found = try store.unusedImages(displayed: env.empty)
        try Data([1, 2]).write(to: URL(fileURLWithPath: replaced.path), options: .atomic)
        let result = try store.cleanImages(Set(found), displayed: env.empty) { file in
            #expect(file.resolvingSymlinksInPath() == URL(fileURLWithPath: retained.path).resolvingSymlinksInPath())
            throw CocoaError(.fileWriteNoPermission)
        }
        #expect(result.moved == 0)
        #expect(result.failed == 1)
        #expect(FileManager.default.fileExists(atPath: retained.path))
    }

    @Test("손상된 설정이 있으면 이동 전에 중단")
    func damaged() throws {
        _ = try copy()
        let found = try store.unusedImages(displayed: env.empty)
        try Data([0]).write(to: store.previous)
        #expect(throws: CocoaError.self) {
            try store.cleanImages(Set(found), displayed: env.empty) { _ in Issue.record("이동하면 안 됨") }
        }
    }

    @Test("보존된 설정, 외부 폴더 링크, 앱이 만들지 않은 파일은 제외")
    func unrelated() throws {
        let item = try copy()
        try Data(item.path.utf8).write(to: store.root.appendingPathComponent("damaged-settings-test.json"))
        let other = env.root.appendingPathComponent("other")
        let fm = FileManager.default
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.copyItem(at: StickerFactory.webP(), to: other.appendingPathComponent("test.webp"))
        try fm.createSymbolicLink(at: store.images.appendingPathComponent(UUID().uuidString), withDestinationURL: other)
        try fm.copyItem(at: StickerFactory.webP(), to: store.images.appendingPathComponent("test.webp"))
        #expect(try store.unusedImages(displayed: env.empty).isEmpty)
    }

    @Test("표시 유형 변경 전후의 설정이 참조하는 이미지는 정리하지 않는다")
    func mixedDisplayTypes() throws {
        let desktop = try copy()
        var overlay = try copy()
        overlay.displayType = .overlay
        let mixed = Layout(records: [desktop, overlay], floating: false)
        try store.save(mixed)
        var changed = desktop
        changed.displayType = .overlay
        try store.save(Layout(records: [changed], floating: false))
        #expect(try store.read(store.previous) == mixed)
        #expect(try store.unusedImages(displayed: env.empty).isEmpty)
        try store.save(env.empty)
        #expect(try store.unusedImages(displayed: mixed).isEmpty)
    }
}
