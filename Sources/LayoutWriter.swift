import Foundation

// 창 상태는 메인에서 복사하고, 파일 작업은 요청 순서대로 실행한다
@MainActor
final class LayoutWriter {
    private let queue = DispatchQueue(label: "DeskSticker.layout", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 8)
    private let root: URL

    init(root: URL) { self.root = root }

    func save(_ layout: Layout, reason: StickerStore.SaveReason,
              completion: @escaping @MainActor @Sendable (Result<Bool, Error>) -> Void) {
        // 직전 설정을 유지하려면 사용자 변경을 버리거나 합치면 안 된다
        slots.wait()
        queue.async { [root, slots] in
            defer { slots.signal() }
            let result = Result {
                let store = StickerStore(root: root)
                let hadPrevious = store.hasPrevious
                try store.save(layout, reason: reason)
                return !hadPrevious && store.hasPrevious
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // 종료나 직전 설정 복구처럼 디스크 상태가 즉시 필요한 경우에만 기다린다
    func flush() { queue.sync {} }

    func perform<T: Sendable>(_ work: @escaping @Sendable (StickerStore) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [root] in
                continuation.resume(with: Result { try work(StickerStore(root: root)) })
            }
        }
    }
}
