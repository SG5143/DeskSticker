import Foundation
import Testing

@testable import DeskSticker

@Suite("설정 저장 순서")
@MainActor struct LayoutWriterTests {
    @Test("대기 한도를 넘는 변경도 순서대로 저장하고 자동 저장은 직전 설정을 유지한다")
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
        let current = try await writer.perform { try $0.read($0.current) }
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
        let unused = try await writer.perform { [layout = env.layout] store in
            try store.unusedImages(displayed: layout)
        }
        #expect(unused.isEmpty)
        writer.save(env.empty, reason: .userChange) { _ in }
        writer.flush()
        #expect(try env.store.read(env.store.previous).records.first?.path == env.item.path)
    }
}
