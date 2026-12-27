import Foundation
import os

// 파일 작업은 저장을 합칠 수 없는 경계다. 먼저 들어온 작업의 순서를 유지한다
struct LayoutWorkQueue: Sendable {
    struct Save: Sendable {
        let layout: Layout
        let reason: StickerStore.SaveReason
        let completion: @MainActor @Sendable (Result<Bool, Error>) -> Void
    }

    enum Job: Sendable {
        case save(Save)
        case operation(@Sendable (StickerStore) -> Void)

        var save: Save? {
            if case .save(let request) = self { return request }
            return nil
        }
    }

    static let limit = 32
    // 파일 작업 7건이 저장을 8개 구간으로 나눠도 25건 중 최소 4건은 연속된다
    static let operationLimit = (limit - 1) / 4
    private var jobs: [Job] = []
    private var operations = 0
    var count: Int { jobs.count }

    mutating func enqueue(_ job: Job) throws {
        if case .operation = job, operations == Self.operationLimit { throw QueueError.busy }
        if job.save?.reason == .automatic, jobs.last?.save?.reason == .automatic {
            jobs[jobs.count - 1] = job
            return
        }
        if count == Self.limit {
            try compactSaves()
            if job.save?.reason == .automatic, jobs.last?.save?.reason == .automatic {
                jobs.removeLast()
            }
        }
        if case .operation = job { operations += 1 }
        jobs.append(job)
    }

    mutating func next() -> Job? {
        guard !jobs.isEmpty else { return nil }
        let job = jobs.removeFirst()
        if case .operation = job { operations -= 1 }
        return job
    }

    // 같은 구간에서 뒤의 사용자 변경과 직전 상태가 확정되는 경우만 줄인다
    private mutating func compactSaves() throws {
        var consecutive = 0
        for end in jobs.indices {
            consecutive = jobs[end].save == nil ? 0 : consecutive + 1
            guard consecutive == 4 else { continue }
            let user = jobs[end].save?.reason == .automatic ? end - 1 : end
            let unchanged = jobs[user].save?.layout == jobs[user - 1].save?.layout
            let removed = unchanged ? user : end - 3
            jobs.remove(at: removed)
            if removed > 0, removed < count, jobs[removed - 1].save?.reason == .automatic,
                jobs[removed].save?.reason == .automatic {
                jobs.remove(at: removed - 1)
            }
            return
        }
        throw QueueError.busy
    }

    enum QueueError: LocalizedError {
        case busy
        var errorDescription: String? { "설정 작업이 밀려 있습니다. 잠시 후 다시 시도해 주세요." }
    }
}

@MainActor
final class LayoutWriter {
    typealias Completion = @MainActor @Sendable (Result<Bool, Error>) -> Void

    private struct Pending: Sendable {
        var work = LayoutWorkQueue()
        var running = false
    }

    private let queue = DispatchQueue(label: "DeskSticker.layout", qos: .userInitiated)
    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    private let root: URL

    init(root: URL) { self.root = root }

    // 완료 알림은 실제 기록한 요청에만 전달한다
    func save(_ layout: Layout, reason: StickerStore.SaveReason, completion: @escaping Completion) {
        do {
            try submit(.save(.init(layout: layout, reason: reason, completion: completion)))
        } catch { completion(.failure(error)) }
    }

    // 종료와 동기 테스트에서만 사용한다
    func flush() { queue.sync {} }

    func performAfterPendingSaves<T: Sendable>(_ work: @escaping @Sendable (StickerStore) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try submit(.operation { store in
                    continuation.resume(with: Result { try work(store) })
                })
            } catch { continuation.resume(throwing: error) }
        }
    }

    private func submit(_ job: LayoutWorkQueue.Job) throws {
        let start = try pending.withLock { state in
            try state.work.enqueue(job)
            guard !state.running else { return false }
            state.running = true
            return true
        }
        guard start else { return }
        queue.async { [root, pending] in
            let store = StickerStore(root: root)
            while let next = pending.withLock({ state in
                let job = state.work.next()
                state.running = job != nil
                return job
            }) {
                switch next {
                case .operation(let work):
                    work(store)
                case .save(let request):
                    let result = Result {
                        let hadPrevious = store.hasPrevious
                        try store.save(request.layout, reason: request.reason)
                        return !hadPrevious && store.hasPrevious
                    }
                    DispatchQueue.main.async { [completion = request.completion] in completion(result) }
                }
            }
        }
    }
}
