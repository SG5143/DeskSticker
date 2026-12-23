import Foundation
import Testing

@testable import DeskSticker

@Suite("설정 복구")
struct RecoveryTests {
    let env: TestEnvironment
    var store: StickerStore { env.store }
    let broken = Data("broken".utf8)

    init() throws {
        env = try TestEnvironment()
        try store.save(env.layout)
    }

    @Test("백업에서 위치, 크기와 고정 상태를 복구한다")
    func restoreBackup() throws {
        try broken.write(to: store.current)
        let layout = try #require(try store.restore())
        let item = try #require(layout.records.first)
        #expect(item.path == env.item.path)
        #expect(item.rect == env.item.rect)
        #expect(item.locked)
        #expect(layout.floating)
    }

    @Test("기본 설정과 백업이 모두 손상되면 직전 설정을 사용한다")
    func restorePrevious() throws {
        try store.save(env.empty)
        try store.save(env.layout)
        try broken.write(to: store.current)
        try broken.write(to: store.backup)
        let layout = try #require(try store.restore())
        #expect(layout.records.isEmpty)
    }

    @Test("복구할 파일이 없으면 손상된 원본을 유지한다")
    func preserveCorruptFiles() throws {
        let files = [store.current, store.backup, store.previous]
        for file in files { try broken.write(to: file) }
        #expect(throws: (any Error).self) { try store.restore() }
        for file in files { #expect(try Data(contentsOf: file) == broken) }
    }

    @Test("정상 항목을 살리고 손상 원본 두 개를 따로 보관한다")
    func partialRecovery() throws {
        let mixed = try env.damagedLayout()
        try mixed.write(to: store.current)
        try broken.write(to: store.backup)
        let layout = try #require(try store.restore())
        #expect(layout.records.count == 1)
        #expect(layout.records.first?.locked == true)
        #expect(layout.floating)
        #expect(store.recoveryMessage != nil)
        let preserved = try FileManager.default.contentsOfDirectory(
            at: store.root, includingPropertiesForKeys: nil
        )
        .filter { $0.lastPathComponent.hasPrefix("damaged-") }.map { try Data(contentsOf: $0) }
        #expect(preserved.contains(mixed))
        #expect(preserved.contains(broken))
        #expect(try store.read(store.backup).records.first?.path == env.item.path)
        _ = try store.restore()
        #expect(store.recoveryMessage == nil)
    }

    @Test("오래된 빈 백업으로 정상 항목을 덮어쓰지 않는다")
    func staleBackup() throws {
        try store.save(env.empty)
        try FileManager.default.removeItem(at: store.previous)
        try env.damagedLayout().write(to: store.current)
        let layout = try #require(try store.restore())
        #expect(layout.records.first?.path == env.item.path)
    }

    @Test("지원하지 않는 버전은 원본을 보존한다")
    func futureVersion() throws {
        let future = Data(#"{"version":2,"stickers":"new format"}"#.utf8)
        try future.write(to: store.current)
        #expect(throws: (any Error).self) { try store.restore() }
        #expect(try Data(contentsOf: store.current) == future)
    }

    @Test("사용자가 비운 목록을 유지한다")
    func intentionalEmpty() throws {
        try store.save(env.empty)
        let layout = try #require(try store.restore())
        #expect(layout.records.isEmpty)
    }

    @Test("실행 중 설정이 손상되면 저장을 거부한다")
    func refuseOverwrite() throws {
        try broken.write(to: store.current)
        #expect(throws: (any Error).self) { try store.save(env.empty) }
        #expect(try Data(contentsOf: store.current) == broken)
    }
}
