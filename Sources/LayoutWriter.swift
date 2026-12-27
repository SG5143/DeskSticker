import Foundation
import os

// 창 상태는 메인에서 복사하고 파일 작업은 요청 순서대로 실행한다
@MainActor
final class LayoutWriter {
    typealias Completion = @MainActor @Sendable (Result<Bool, Error>) -> Void

    private struct Request: Sendable {
        let layout: Layout
        let reason: StickerStore.SaveReason
        let completion: Completion
    }

    private struct Pending: Sendable {
        static let limit = 32
        var requests: [Request] = []
        var running = false

        mutating func append(_ request: Request) {
            if request.reason == .automatic, requests.last?.reason == .automatic {
                requests[requests.count - 1] = request
                return
            }
            if requests.count == Self.limit {
                // 연속 자동 저장은 이미 합쳤으므로 마지막 두 건 중 하나는 사용자 변경이다
                let user = requests.count - (requests.last?.reason == .automatic ? 2 : 1)
                let before = user - 1
                let removed: Int
                if requests[user].layout == requests[before].layout {
                    // 동일한 상태를 다시 저장해도 직전 설정은 바뀌지 않는다
                    removed = user
                } else {
                    // 이 두 건이 현재와 직전 설정을 모두 결정하므로 그 앞의 중간 상태만 생략한다
                    removed = before - 1
                }
                requests.remove(at: removed)
                if removed < requests.count, requests[removed].reason == .automatic,
                    requests[removed - 1].reason == .automatic {
                    requests.remove(at: removed - 1)
                }
            }
            if request.reason == .automatic, requests.last?.reason == .automatic {
                requests.removeLast()
            }
            requests.append(request)
        }
    }

    private let queue = DispatchQueue(label: "DeskSticker.layout", qos: .userInitiated)
    private var pending = OSAllocatedUnfairLock(initialState: Pending())
    private let root: URL

    init(root: URL) { self.root = root }

    // 완료 알림은 실제 기록한 요청에만 전달한다
    func save(_ layout: Layout, reason: StickerStore.SaveReason, completion: @escaping Completion) {
        let request = Request(layout: layout, reason: reason, completion: completion)
        let start = pending.withLock { state in
            state.append(request)
            guard !state.running else { return false }
            state.running = true
            return true
        }
        guard start else { return }
        queue.async { [root, pending] in
            let store = StickerStore(root: root)
            while let request = pending.withLock({ state -> Request? in
                guard !state.requests.isEmpty else {
                    state.running = false
                    return nil
                }
                return state.requests.removeFirst()
            }) {
                let result = Result {
                    let hadPrevious = store.hasPrevious
                    try store.save(request.layout, reason: request.reason)
                    return !hadPrevious && store.hasPrevious
                }
                let completion = request.completion
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    // 종료와 동기 테스트에서만 사용한다
    func flush() { queue.sync {} }

    func perform<T: Sendable>(_ work: @escaping @Sendable (StickerStore) throws -> T) async throws -> T {
        // 앞선 저장 묶음을 닫아 이후 요청이 조회나 복구보다 먼저 실행되지 않게 한다
        pending = OSAllocatedUnfairLock(initialState: Pending())
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [root] in
                continuation.resume(with: Result { try work(StickerStore(root: root)) })
            }
        }
    }
}
