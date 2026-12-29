import Foundation
import Testing

@testable import DeskStickerUI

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
        try broken.write(to: store.current)
        try broken.write(to: store.backup)
        let layout = try #require(try store.restore())
        #expect(layout.records.first?.path == env.item.path)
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
        #expect(layout.records.first?.displayType == .overlay)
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
        let future = Data(#"{"version":3,"stickers":"new format"}"#.utf8)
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

    @Test("잘린 설정을 빈 백업이나 빈 직전 설정으로 덮어쓰지 않는다")
    func truncated() throws {
        let truncated = Data(#"{"version":2,"records":["#.utf8)
        try truncated.write(to: store.current)
        let empty = try JSONEncoder().encode(env.empty)
        try empty.write(to: store.backup)
        try empty.write(to: store.previous)
        #expect(throws: (any Error).self) { try store.restore() }
        #expect(try Data(contentsOf: store.current) == truncated)
        try JSONEncoder().encode(env.layout).write(to: store.previous)
        #expect(try store.restore()?.records.first?.path == env.item.path)
    }

    @Test("정상 항목은 최신 상태를 유지하고 손상된 자리만 복구한다", arguments: [true, false])
    func keepLatest(_ useBackup: Bool) throws {
        var other = env.item
        other.path += ".other"
        let copy = Layout(records: [other, env.item], floating: true)
        try JSONEncoder().encode(copy).write(to: useBackup ? store.backup : store.previous)
        var latest = env.item
        latest.rect.origin.x = 99
        latest.locked.toggle()
        latest.displayType = .overlay
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(latest))
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": [NSNull(), row]
        ] as [String: Any]).write(to: store.current)
        for _ in 0..<2 {
            let restored = try #require(try store.restore())
            #expect(restored.records.map(\.path) == [other.path, latest.path])
            #expect(restored.records.last?.rect == latest.rect)
            #expect(restored.records.last?.locked == latest.locked)
            #expect(restored.records.last?.displayType == .overlay)
            #expect(!restored.floating)
        }
    }

    @Test("동일한 경로와 유형의 오래된 백업이 최신 위치와 고정을 되돌리지 않는다")
    func staleState() throws {
        var latest = env.item
        latest.rect.origin.x = 99
        latest.locked.toggle()
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(latest))
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": true, "records": [row, NSNull()]
        ] as [String: Any]).write(to: store.current)
        let restored = try #require(try store.restore())
        #expect(restored.records.count == 1)
        #expect(restored.records.first?.rect == latest.rect)
        #expect(restored.records.first?.locked == latest.locked)
        #expect(try store.read(store.backup).records.first?.rect == latest.rect)
    }

    @Test("길이와 순서가 다른 백업에서 경로로 복구하고 나머지 원본을 보존한다")
    func recoverByPath() throws {
        var b = env.item
        b.path += ".b"
        b.displayType = .overlay
        var extra = b
        extra.path += ".extra"
        let backup = try JSONEncoder().encode(Layout(records: [b, extra, env.item], floating: true))
        try backup.write(to: store.backup)
        var latest = env.item
        latest.rect.origin.x = 91
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(latest))
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false,
            "records": [row, ["path": b.path], NSNull(), NSNull()] as [Any]
        ] as [String: Any]).write(to: store.current)
        for _ in 0..<2 {
            let result = try #require(try store.restore())
            #expect(result.records.map(\.path) == [latest.path, b.path])
            #expect(result.records.first?.rect == latest.rect)
            #expect(result.records.last?.displayType == .overlay)
        }
        let files = try FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)
        let saved = try #require(files.first { $0.lastPathComponent.hasPrefix("damaged-backup-") })
        #expect(try Data(contentsOf: saved) == backup)
    }

    @Test("중복된 경로는 임의로 연결하지 않는다")
    func ambiguous() throws {
        var b = env.item
        b.path += ".b"
        try JSONEncoder().encode(Layout(records: [env.item, b, b], floating: false)).write(to: store.backup)
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item))
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": [row, ["path": b.path]] as [Any]
        ] as [String: Any]).write(to: store.current)
        let result = try #require(try store.restore())
        #expect(result.records.map(\.path) == [env.item.path])
    }

    @Test("이전 표시 값이 없거나 잘못되면 정상 사본에서 복구한다", arguments: [true, false])
    func legacyFlag(_ usePrevious: Bool) throws {
        if usePrevious {
            try JSONEncoder().encode(env.layout).write(to: store.previous)
            try broken.write(to: store.backup)
        }
        var latest = env.item
        latest.rect.origin.x = 123
        var row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(latest)) as? [String: Any])
        row.removeValue(forKey: "displayType")
        var object: [String: Any] = ["version": 1, "records": [row]]
        if usePrevious { object["floating"] = 0 }
        try JSONSerialization.data(withJSONObject: object).write(to: store.current)
        let result = try #require(try store.restore())
        #expect(result.floating)
        #expect(result.records.first?.displayType == .overlay)
        #expect(result.records.first?.rect == latest.rect)
        #expect(try store.read(store.backup).floating)
    }

    @Test("복구되지 않은 항목만 제외 수에 반영하고 재실행 시 안내를 지운다")
    func remainingGaps() throws {
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item))
        var other = env.item
        other.path += ".other"
        try JSONEncoder().encode(Layout(records: [other], floating: false)).write(to: store.backup)
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false,
            "records": [NSNull(), row, ["path": other.path], ["path": "/missing"]] as [Any]
        ] as [String: Any]).write(to: store.current)
        let layout = try #require(try store.restore())
        #expect(layout.records.map(\.path) == [env.item.path, other.path])
        #expect(store.recoveryMessage?.contains("손상된 항목 2개") == true)
        _ = try store.restore()
        #expect(store.recoveryMessage == nil)
    }

    private func damaged(_ rows: [Any], at file: URL) throws {
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": rows
        ] as [String: Any]).write(to: file)
    }

    @Test("현재 항목을 모두 읽지 못하면 잘못된 경로에 관계없이 정상 백업을 사용한다",
          arguments: ["bad", "/unknown"])
    func unusablePrimary(_ path: String) throws {
        try damaged([["path": path]], at: store.current)
        let result = try #require(try store.restore())
        #expect(result.records.first?.path == env.item.path)
        #expect(result.floating)
    }

    @Test("서로 다른 행이 손상된 사본을 합치고 최신 상태와 원래 순서를 유지한다")
    func complementaryCopies() throws {
        let b = env.item.replacingPath(with: "/b")
        var latest = env.item
        latest.rect.origin.x = 321
        let aRow = try JSONSerialization.jsonObject(with: JSONEncoder().encode(latest))
        let bRow = try JSONSerialization.jsonObject(with: JSONEncoder().encode(b))
        try damaged([aRow, ["path": b.path]], at: store.current)
        try damaged([bRow, ["path": latest.path]], at: store.backup)
        for _ in 0..<2 {
            let result = try #require(try store.restore())
            #expect(result.records.map(\.path) == [latest.path, b.path])
            #expect(result.records.first?.rect == latest.rect)
        }
        #expect(try store.read(store.backup).records.count == 2)
    }

    @Test("백업의 손상 행과 정상 행에 같은 경로가 있으면 직전 설정에서 찾는다")
    func ambiguousPartialCopy() throws {
        var b = env.item.replacingPath(with: "/b")
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item))
        let bRow = try JSONSerialization.jsonObject(with: JSONEncoder().encode(b))
        try damaged([row, ["path": b.path]], at: store.current)
        try damaged([bRow, ["path": b.path]], at: store.backup)
        b.rect.origin.x = 812
        try JSONEncoder().encode(Layout(records: [b], floating: false)).write(to: store.previous)
        let result = try #require(try store.restore())
        #expect(result.records.last?.rect == b.rect)
    }

    @Test("백업과 직전 설정을 차례로 사용해도 원래 행 순서를 지킨다")
    func combineThreeCopies() throws {
        let a = env.item
        let b = a.replacingPath(with: "/b")
        let c = a.replacingPath(with: "/c")
        let encoder = JSONEncoder()
        let aRow = try JSONSerialization.jsonObject(with: encoder.encode(a))
        let bRow = try JSONSerialization.jsonObject(with: encoder.encode(b))
        try damaged([["path": c.path], aRow, ["path": b.path]], at: store.current)
        try damaged([bRow, NSNull()], at: store.backup)
        let previous = try encoder.encode(Layout(records: [c], floating: true))
        try previous.write(to: store.previous)
        let result = try #require(try store.restore())
        #expect(result.records.map(\.path) == [c.path, a.path, b.path])
        #expect(!result.floating)
        #expect(try Data(contentsOf: store.previous) == previous)
    }

    private func writeLegacy(_ record: Record, to file: URL, extra: [Any] = []) throws {
        var row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        row.removeValue(forKey: "displayType")
        try JSONSerialization.data(withJSONObject: [
            "version": 1, "records": [row] + extra
        ] as [String: Any]).write(to: file)
    }

    @Test("이전 기본값 복구 시 새 형식에서 가져온 항목의 표시 유형을 유지한다", arguments: [true, false])
    func mixedVersions(_ floating: Bool) throws {
        var b = env.item.replacingPath(with: "/b")
        b.displayType = floating ? .desktop : .overlay
        try writeLegacy(env.item, to: store.current, extra: [["path": b.path]])
        try JSONEncoder().encode(Layout(records: [b], floating: floating)).write(to: store.backup)
        for _ in 0..<2 {
            let layout = try #require(try store.restore())
            #expect(layout.records.map(\.displayType) == [DisplayType(floating: floating), b.displayType])
            #expect(layout.floating == floating)
        }
    }

    @Test("이전 백업에서 위치를 가져오고 직전 설정에서 표시 유형만 보완한다")
    func recoverTypeOnly() throws {
        let a = try JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item))
        var b = env.item.replacingPath(with: "/b")
        try damaged([["path": b.path], a], at: store.current)
        try writeLegacy(b, to: store.backup)
        b.displayType = .overlay
        b.locked.toggle()
        b.rect.origin.x = 812
        try JSONEncoder().encode(Layout(records: [b], floating: false)).write(to: store.previous)
        let layout = try #require(try store.restore())
        let restored = try #require(layout.records.first)
        #expect(restored.displayType == .overlay)
        #expect(restored.rect == env.item.rect)
        #expect(restored.locked == env.item.locked)
        #expect(layout.records.last == env.item)
        #expect(try store.read(store.backup) == layout)
    }

    @Test("직전 설정에서 기본값을 보완해도 중간에 삽입한 명시적 유형은 유지한다")
    func preserveInsertedType() throws {
        var b = env.item.replacingPath(with: "/b")
        b.displayType = .overlay
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(b))
        try writeLegacy(env.item, to: store.current, extra: [["path": b.path]])
        try JSONSerialization.data(withJSONObject: [
            "version": 2, "records": [encoded]
        ] as [String: Any]).write(to: store.backup)
        try JSONEncoder().encode(env.empty).write(to: store.previous)
        let result = try #require(try store.restore())
        #expect(result.records.map(\.displayType) == [.desktop, .overlay])
        #expect(try store.read(store.current) == result)
    }

    @Test("표시 유형이 확인되지 않은 경로가 직전 설정에 중복되면 임의로 연결하지 않는다")
    func ambiguousType() throws {
        let a = try JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item))
        var b = env.item.replacingPath(with: "/b")
        try damaged([a, ["path": b.path]], at: store.current)
        try writeLegacy(b, to: store.backup)
        b.displayType = .overlay
        try JSONEncoder().encode(Layout(records: [b, b], floating: true)).write(to: store.previous)
        let result = try #require(try store.restore())
        #expect(result.records.map(\.displayType) == [.desktop, .desktop])
        #expect(store.recoveryMessage != nil)
    }
}
