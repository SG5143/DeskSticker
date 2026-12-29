import Foundation
import Testing

@testable import DeskStickerUI

@Suite("설정 저장 순서")
@MainActor struct LayoutWriterTests {
    @Test("연속 변경을 순서대로 저장하고 자동 저장은 직전 설정을 유지한다")
    func ordered() async throws {
        let env = try TestEnvironment()
        let store = env.store
        let writer = LayoutWriter(root: store.root)
        var layout = env.layout
        for index in 0..<20 {
            layout.records[0].rect.origin.x = CGFloat(index)
            writer.save(layout, reason: .userChange) { result in
                if case .failure(let error) = result { Issue.record(error) }
            }
        }
        let current = try await writer.performAfterPendingSaves { try $0.read($0.current) }
        #expect(current.records.first?.rect.origin.x == 19)
        layout.records[0].rect.origin.x = 20
        writer.save(layout, reason: .automatic) { _ in }
        writer.flush()
        #expect(try store.read(store.current).records.first?.rect.origin.x == 20)
        #expect(try store.read(store.backup).records.first?.rect.origin.x == 20)
        #expect(try store.read(store.previous).records.first?.rect.origin.x == 18)
    }

    @Test("저장 실패를 전달하고 이후 요청은 정상 처리한다")
    func failedWrite() async throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        var invalid = env.layout
        invalid.records[0].rect = .zero
        let failed = await withCheckedContinuation { continuation in
            writer.save(invalid, reason: .userChange) { result in
                if case .failure = result { continuation.resume(returning: true) }
                else { continuation.resume(returning: false) }
            }
        }
        #expect(failed)
        #expect(!FileManager.default.fileExists(atPath: env.store.current.path))
        writer.save(env.layout, reason: .userChange) { _ in }
        writer.flush()
        #expect(try env.store.read(env.store.current).records.first?.path == env.item.path)
    }

    @Test("창 없이 표시 유형을 바꾸고 종료하면 마지막 변경과 직전 설정이 남는다")
    func termination() async throws {
        let env = try TestEnvironment()
        try env.store.save(env.empty)
        let manager = StickerManager(store: env.store)
        try await manager.start()
        manager.windows.replace(with: Layout(records: [env.item], floating: false))
        manager.changed()
        manager.toggleLevel()
        manager.saveBeforeTermination()
        #expect(try env.store.read(env.store.current).records.first?.displayType == .overlay)
        #expect(try env.store.read(env.store.previous).records.first?.displayType == .desktop)
    }

    @Test("정리 대상 조회는 앞선 저장을 반영하고 이후 저장은 조회가 끝난 뒤 처리한다")
    func cleanup() async throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        writer.save(env.layout, reason: .userChange) { _ in }
        let unused = try await writer.performAfterPendingSaves { [layout = env.layout] store in
            try store.unusedImages(displayed: layout)
        }
        #expect(unused.isEmpty)
        writer.save(env.empty, reason: .userChange) { _ in }
        writer.flush()
        #expect(try env.store.read(env.store.previous).records.first?.path == env.item.path)
    }

    @Test("연속 자동 저장은 합치되 사용자 변경 전후의 경계는 유지한다")
    func coalescing() async throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        var layout = env.layout
        for index in 0..<200 {
            layout.records[0].rect.origin.x = CGFloat(index)
            writer.save(layout, reason: index == 100 ? .userChange : .automatic) { _ in }
        }
        let previous = try await writer.performAfterPendingSaves { try $0.read($0.previous) }
        #expect(previous.records.first?.rect.origin.x == 99)
        #expect(try env.store.read(env.store.current).records.first?.rect.origin.x == 199)
    }

    @Test("반복 오류는 한 번만 알리고 성공 이후에는 같은 오류도 다시 알린다")
    func alerts() throws {
        let env = try TestEnvironment()
        let manager = StickerManager(store: env.store)
        var count = 0
        manager.onSaveError = { _ in count += 1 }
        let failure = CocoaError(.fileWriteNoPermission)
        for _ in 0..<10 { manager.handleSaveResult(.failure(failure)) }
        #expect(count == 1)
        manager.handleSaveResult(.failure(CocoaError(.fileWriteOutOfSpace)))
        #expect(count == 2)
        manager.handleSaveResult(.success(.init(createdPrevious: false)))
        manager.handleSaveResult(.failure(CocoaError(.fileWriteOutOfSpace)))
        #expect(count == 3)
    }

    @Test("누락 항목의 삭제 저장이 실패하면 창 목록을 유지하고 다시 시도할 수 있다")
    func removeFailure() async throws {
        let env = try TestEnvironment()
        try env.store.save(env.empty)
        let manager = StickerManager(store: env.store)
        try await manager.start()
        manager.windows.replace(with: env.layout)
        let entry = try #require(manager.windows.entries.first)
        let original = try Data(contentsOf: env.store.current)
        try Data("broken".utf8).write(to: env.store.current)
        await #expect(throws: (any Error).self) { try await manager.removeMissing(entry) }
        #expect(manager.ready)
        #expect(manager.windows.entries.first === entry)
        try original.write(to: env.store.current)
        manager.changed()
        try await manager.removeMissing(entry)
        #expect(manager.windows.entries.isEmpty)
        #expect(try env.store.read(env.store.previous).records.first?.path == env.item.path)
        #expect(try env.store.read(env.store.current).records.isEmpty)
    }

    @Test("저장 요청이 몰려도 마지막 사용자 변경 직전의 상태와 마지막 자동 저장이 남는다")
    func burst() throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        var layout = env.layout
        for i in 0..<128 {
            layout.records[0].rect.origin.x = CGFloat(i)
            writer.save(layout, reason: .userChange) { _ in }
        }
        layout.records[0].rect.origin.x = 999
        writer.save(layout, reason: .automatic) { _ in }
        writer.flush()
        #expect(try env.store.read(env.store.previous).records.first?.rect.origin.x == 126)
        #expect(try env.store.read(env.store.current).records.first?.rect.origin.x == 999)
    }

    @Test("같은 상태를 반복 저장해도 마지막으로 달랐던 직전 설정을 유지한다")
    func repeatedBurst() throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        var layout = env.layout
        for i in 0..<128 {
            layout.records[0].rect.origin.x = CGFloat(min(i, 30))
            writer.save(layout, reason: .userChange) { _ in }
        }
        writer.flush()
        #expect(try env.store.read(env.store.previous).records.first?.rect.origin.x == 29)
        #expect(try env.store.read(env.store.current).records.first?.rect.origin.x == 30)
    }

    @Test("복구 확인 중 변경이 생기면 복구를 취소하고 변경을 저장한다")
    func editDuringConfirmation() async throws {
        let env = try TestEnvironment()
        try env.store.save(env.empty)
        let manager = StickerManager(store: env.store)
        try await manager.start()
        manager.windows.replace(with: Layout(records: [env.item], floating: false))
        manager.changed()
        try await manager.restorePreviousLayout { _ in
            manager.toggleLevel()
            return true
        }
        manager.flushSaves()
        #expect(manager.ready && !manager.restoring)
        #expect(manager.windows.layout.records.first?.displayType == .overlay)
        #expect(try env.store.read(env.store.current) == manager.windows.layout)
    }

    @Test("복구 확정 중에는 이전 목록의 편집을 막고 완료 후 다시 허용한다")
    func protectRestore() async throws {
        let env = try TestEnvironment()
        try env.store.save(env.empty)
        let manager = StickerManager(store: env.store)
        try await manager.start()
        manager.windows.replace(with: env.layout)
        manager.changed()
        var attempted = false
        manager.onMenuChange = { [weak manager] in
            guard let manager, !manager.ready, !attempted else { return }
            attempted = true
            manager.toggleLevel()
            #expect(manager.windows.layout == env.layout)
        }
        try await manager.restorePreviousLayout { _ in true }
        #expect(attempted)
        #expect(manager.windows.layout == env.empty)
        #expect(try env.store.read(env.store.previous) == env.layout)
        manager.toggleLevel()
        manager.flushSaves()
        #expect(try env.store.read(env.store.current).floating)
    }

    @Test("복구 저장에 실패해도 현재 목록과 편집 가능 상태를 유지한다")
    func restoreFailure() async throws {
        let env = try TestEnvironment()
        try env.store.save(env.empty)
        let manager = StickerManager(store: env.store)
        try await manager.start()
        manager.windows.replace(with: env.layout)
        manager.changed()
        manager.flushSaves()
        try Data("broken".utf8).write(to: env.store.current)
        await #expect(throws: (any Error).self) {
            try await manager.restorePreviousLayout { _ in true }
        }
        #expect(manager.ready && !manager.restoring)
        #expect(manager.windows.layout == env.layout)
        #expect(try env.store.read(env.store.previous) == env.empty)
    }

    @Test("직전 설정이 처음 생길 때만 저장 결과로 메뉴 갱신을 요청한다")
    func previousCreated() async throws {
        let env = try TestEnvironment()
        let writer = LayoutWriter(root: env.store.root)
        let manager = StickerManager(store: env.store)
        var updates = 0
        manager.onMenuChange = { updates += 1 }

        func write(_ layout: Layout, _ reason: StickerStore.SaveReason) async throws -> Bool {
            let result: Result<StickerStore.SaveResult, Error> = await withCheckedContinuation { continuation in
                writer.save(layout, reason: reason) { continuation.resume(returning: $0) }
            }
            manager.handleSaveResult(result)
            return try result.get().createdPrevious
        }

        let initial = try await write(env.empty, .userChange)
        let automatic = try await write(env.layout, .automatic)
        let unchanged = try await write(env.layout, .userChange)
        #expect(!initial && !automatic && !unchanged)
        #expect(updates == 0)
        let created = try await write(env.empty, .userChange)
        #expect(created)
        #expect(try env.store.read(env.store.previous) == env.layout)
        let replaced = try await write(env.layout, .userChange)
        #expect(!replaced)
        #expect(try env.store.read(env.store.previous) == env.empty)
        #expect(updates == 1)
    }

    @Test("오류 종류와 설명만 비교하고 원본 오류의 부가 정보는 보관하지 않는다")
    func errorIdentity() throws {
        let env = try TestEnvironment()
        let manager = StickerManager(store: env.store)
        var alerts = 0
        manager.onSaveError = { _ in alerts += 1 }
        func report(_ domain: String, _ code: Int, _ message: String, extra: NSObject = NSObject()) {
            let error = NSError(domain: domain, code: code,
                userInfo: [NSLocalizedDescriptionKey: message, "extra": extra])
            manager.handleSaveResult(.failure(error))
        }
        weak var retained: NSObject?
        autoreleasepool {
            let extra = NSObject()
            retained = extra
            report("one", 1, "A", extra: extra)
        }
        #expect(retained == nil)
        report("one", 1, "A")
        #expect(alerts == 1)
        report("one", 1, "B")
        report("one", 2, "B")
        report("two", 2, "B")
        #expect(alerts == 4)
    }
}
