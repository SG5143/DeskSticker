import Foundation
import Testing

@testable import DeskStickerUI

@Suite("항목별 표시 유형")
struct DisplayTypeTests {
    let env: TestEnvironment
    var store: StickerStore { env.store }

    init() throws { env = try TestEnvironment() }

    func legacyRow() throws -> [String: Any] {
        var row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(env.item)) as? [String: Any])
        row.removeValue(forKey: "displayType")
        return row
    }

    @Test("이전 전체 표시 설정을 이전하고 직전 파일은 유지한다", arguments: [true, false])
    func migrate(_ floating: Bool) throws {
        try store.save(env.empty)
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 1, "floating": floating, "records": [try legacyRow()]
        ] as [String: Any])
        for file in [store.current, store.backup, store.previous] { try data.write(to: file) }
        _ = try store.restore()
        #expect(store.recoveryMessage == nil)
        for file in [store.current, store.backup, store.previous] {
            let layout = try store.read(file)
            #expect(layout.records.first?.displayType == (floating ? .overlay : .desktop))
            #expect(layout.records.first?.rect == env.item.rect)
            #expect(layout.records.first?.locked == true)
        }
        #expect(try Data(contentsOf: store.previous) == data)
        #expect(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: store.current)).version == 2)
    }

    @Test("기존 사용자 설정에서 이미지를 보관할 때 유형을 유지한다", arguments: [true, false])
    func preferences(_ array: Bool) throws {
        let prefs = try #require(UserDefaults(suiteName: UUID().uuidString))
        try Data([1]).write(to: URL(fileURLWithPath: env.item.path))
        var values: [String: Any] = ["floating": true, "path": env.item.path]
        if array { values["stickers"] = try JSONSerialization.data(withJSONObject: [legacyRow()]) }
        prefs.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        let layout = try store.loadInitialLayout(defaultOrigin: .zero, prefs: prefs)
        let item = try #require(layout.records.first)
        #expect(item.path.hasPrefix(store.images.path + "/"))
        #expect(item.displayType == .overlay)
    }

    @Test("유형이 섞인 목록을 반복 저장하고 백업에서 복구한다")
    func mixed() throws {
        var overlay = env.item
        overlay.displayType = .overlay
        let layout = Layout(records: [overlay, env.item], floating: false)
        try store.save(layout)
        try store.save(layout)
        #expect(!store.hasPrevious)
        try Data("broken".utf8).write(to: store.current)
        for _ in 0..<2 {
            let restored = try #require(try store.restore())
            #expect(restored.records.map(\.displayType) == [.overlay, .desktop])
        }
        try store.save(env.empty)
        #expect(try store.read(store.previous).records.map(\.displayType) == [.overlay, .desktop])
    }

    @Test("새 형식의 유형이 없거나 잘못되면 빈 목록으로 덮어쓰지 않는다")
    func invalidTypes() throws {
        try store.save(env.layout)
        var unknown = try legacyRow()
        unknown["displayType"] = "unknown"
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": true, "records": [try legacyRow(), unknown]
        ] as [String: Any])
        for file in [store.current, store.backup] { try data.write(to: file) }
        #expect(throws: (any Error).self) { try store.restore() }
        #expect(try Data(contentsOf: store.current) == data)
    }

    @Test("지원하지 않는 백업과 직전 설정을 저장으로 덮어쓰지 않는다", arguments: [true, false])
    func protectFuture(_ backup: Bool) throws {
        try store.save(env.layout)
        let file = backup ? store.backup : store.previous
        let data = Data(#"{"version":3}"#.utf8)
        try data.write(to: file)
        let original = try Data(contentsOf: store.current)
        #expect(throws: (any Error).self) { try store.save(env.empty) }
        #expect(try Data(contentsOf: file) == data)
        #expect(try Data(contentsOf: store.current) == original)
    }

    @Test("유형이 손상된 항목만 제외하고 원본을 보존한다")
    func partial() throws {
        try store.save(env.empty)
        var row = try legacyRow()
        row["displayType"] = "overlay"
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": [row, try legacyRow()]
        ] as [String: Any])
        try data.write(to: store.current)
        let layout = try #require(try store.restore())
        #expect(layout.records.map(\.displayType) == [.overlay])
        let files = try FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)
        let original = try #require(files.first { $0.lastPathComponent.hasPrefix("damaged-settings-") })
        #expect(try Data(contentsOf: original) == data)
    }

    @Test("목록을 복원할 때 유형을 유지하고 전체 표시를 바꿀 때만 일괄 변경한다")
    @MainActor func toggle() throws {
        let windows = StickerWindows()
        var overlay = env.item
        overlay.displayType = .overlay
        windows.replace(with: Layout(records: [env.item, overlay], floating: false))
        #expect(windows.layout.records.map(\.displayType) == [.desktop, .overlay])
        windows.toggleLevel()
        #expect(windows.layout.records.map(\.displayType) == [.overlay, .overlay])
        windows.toggleLevel()
        #expect(windows.layout.records.map(\.displayType) == [.desktop, .desktop])
    }

    @Test("유형이 누락된 목록을 빈 백업으로 덮어쓰지 않는다")
    func emptyBackup() throws {
        try store.save(env.empty)
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": [try legacyRow()]
        ] as [String: Any])
        try data.write(to: store.current)
        #expect(throws: (any Error).self) { try store.restore() }
        #expect(try Data(contentsOf: store.current) == data)
        try JSONEncoder().encode(env.layout).write(to: store.previous)
        let restored = try #require(try store.restore())
        #expect(restored.records.first?.path == env.item.path)
    }

    @Test("백업에서 같은 경로의 개수나 유형이 달라지면 현재 정상 항목을 유지한다", arguments: [true, false])
    func duplicatedPaths(_ sameType: Bool) throws {
        var item = env.item
        item.displayType = sameType ? .overlay : .desktop
        try store.save(Layout(records: sameType ? [item] : [item, item], floating: false))
        var row = try legacyRow()
        row["displayType"] = "overlay"
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 2, "floating": false, "records": [row, row, NSNull()] as [Any]
        ] as [String: Any])
        try data.write(to: store.current)
        let restored = try #require(try store.restore())
        #expect(restored.records.map(\.displayType) == [.overlay, .overlay])
    }

    @Test("표시 유형만 변경해도 직전 유형을 보존한다")
    func typeOnly() throws {
        var layout = env.layout
        try store.save(layout)
        layout.records[0].displayType = .overlay
        try store.save(layout)
        #expect(try store.read(store.previous).records.first?.displayType == .desktop)
        #expect(try store.read(store.current).records.first?.displayType == .overlay)
    }

    @Test("파일이 없는 항목도 앱 시작과 종료를 반복하면 개별 유형을 유지한다")
    @MainActor func restartMissingItems() async throws {
        var overlay = env.item.replacingPath(with: env.root.appendingPathComponent("missing.png").path)
        overlay.displayType = .overlay
        overlay.locked = false
        let mixed = Layout(records: [env.item, overlay], floating: true)
        try store.save(mixed)
        for _ in 0..<2 {
            let manager = StickerManager(store: store)
            try await manager.start()
            #expect(manager.windows.entries.allSatisfy { $0.panel == nil })
            #expect(manager.windows.layout == mixed)
            manager.saveBeforeTermination()
            #expect(try store.read(store.current) == mixed)
            #expect(try store.read(store.backup) == mixed)
            #expect(!store.hasPrevious)
        }
    }
}
