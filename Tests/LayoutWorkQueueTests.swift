import Foundation
import Testing

@testable import DeskStickerUI

@Suite("저장 대기열 정책")
struct LayoutWorkQueueTests {
    private func save(_ x: Int, automatic: Bool = false) -> LayoutWorkQueue.Job {
        let record = Record(path: "/a", rect: CGRect(x: x, y: 0, width: 50, height: 50), locked: false)
        let layout = Layout(records: [record], floating: false)
        return .save(.init(layout: layout, reason: automatic ? .automatic : .userChange) { _ in })
    }

    private func drain(_ queue: inout LayoutWorkQueue) -> [Int] {
        var order: [Int] = []
        while let job = queue.next() {
            switch job {
            case .operation: order.append(-1)
            case .save(let request): order.append(Int(request.layout.records[0].rect.origin.x))
            }
        }
        return order
    }

    @Test("연속 자동 저장만 합치고 조회와 사용자 변경의 순서를 유지한다")
    func boundaries() throws {
        var queue = LayoutWorkQueue()
        try queue.enqueue(save(1, automatic: true))
        try queue.enqueue(save(2, automatic: true))
        try queue.enqueue(.operation { _ in })
        try queue.enqueue(save(3, automatic: true))
        try queue.enqueue(save(4))
        try queue.enqueue(save(5, automatic: true))
        try queue.enqueue(save(6, automatic: true))
        #expect(drain(&queue) == [2, -1, 3, 4, 6])
    }

    @Test("한도 직전과 직후에도 최신 두 상태가 남는다", arguments: [31, 32, 33, 128])
    func limit(_ count: Int) throws {
        var queue = LayoutWorkQueue()
        for i in 0..<count { try queue.enqueue(save(i)) }
        #expect(queue.count == min(count, LayoutWorkQueue.limit))
        let order = drain(&queue)
        #expect(order.suffix(2) == [count - 2, count - 1])
        #expect(order == order.sorted())
    }

    @Test("조회가 사이에 있어도 전체 한도를 지키고 각 구간의 마지막 두 상태를 보존한다")
    func interleaved() throws {
        var queue = LayoutWorkQueue()
        for group in 0...LayoutWorkQueue.operationLimit {
            if group > 0 { try queue.enqueue(.operation { _ in }) }
            for index in 0..<40 {
                try queue.enqueue(save(group * 100 + index))
                #expect(queue.count <= LayoutWorkQueue.limit)
            }
        }
        #expect(throws: LayoutWorkQueue.QueueError.busy) { try queue.enqueue(.operation { _ in }) }
        let groups = drain(&queue).split(separator: -1)
        #expect(groups.count == LayoutWorkQueue.operationLimit + 1)
        for (index, group) in groups.enumerated() {
            #expect(group.suffix(2) == [index * 100 + 38, index * 100 + 39])
        }
        try queue.enqueue(.operation { _ in })
        #expect(queue.count == 1)
    }

    @Test("같은 상태와 자동 저장이 섞여도 직전 설정은 순차 저장과 같다")
    func compareHistory() throws {
        for seed in 1...32 {
            var queue = LayoutWorkQueue()
            var input = [LayoutWorkQueue.Job]()
            for index in 0..<150 {
                let job = save((index * seed / 3) % 7, automatic: (index + seed) % 3 == 0)
                input.append(job)
                try queue.enqueue(job)
            }
            func history(_ jobs: [LayoutWorkQueue.Job]) -> [Layout?] {
                var current: Layout?
                var previous: Layout?
                for job in jobs {
                    guard let save = job.save else { continue }
                    if save.reason == .userChange, current != save.layout { previous = current }
                    current = save.layout
                }
                return [previous, current]
            }
            var output = [LayoutWorkQueue.Job]()
            while let job = queue.next() { output.append(job) }
            #expect(history(input) == history(output))
        }
    }

    @Test("자동 저장 200건 사이의 사용자 변경을 기준으로 세 요청만 남긴다")
    func exactMerge() throws {
        var queue = LayoutWorkQueue()
        for index in 0..<200 {
            try queue.enqueue(save(index, automatic: index != 100))
        }
        #expect(queue.count == 3)
        #expect(drain(&queue) == [99, 100, 199])
    }

    @Test("대기열이 가득 차도 마지막 자동 저장 교체는 앞선 요청을 밀어내지 않는다")
    func replaceAtCapacity() throws {
        var queue = LayoutWorkQueue()
        let prefix = Array(0..<(LayoutWorkQueue.limit - 1))
        for index in prefix { try queue.enqueue(save(index)) }
        try queue.enqueue(save(100, automatic: true))
        try queue.enqueue(save(101, automatic: true))
        #expect(queue.count == LayoutWorkQueue.limit)
        #expect(drain(&queue) == prefix + [101])
    }

    @Test("포화 상태에서 같은 사용자 변경을 줄인 뒤 인접한 자동 저장도 다시 합친다")
    func mergeAfterCompaction() throws {
        var queue = LayoutWorkQueue()
        try queue.enqueue(save(0))
        try queue.enqueue(save(1, automatic: true))
        try queue.enqueue(save(1))
        try queue.enqueue(save(2, automatic: true))
        let suffix = Array(3..<LayoutWorkQueue.limit)
        for index in suffix { try queue.enqueue(save(index)) }
        #expect(drain(&queue) == [0, 2] + suffix)
    }

    @Test("조회 한도에 도달해도 저장은 가능하고 조회 처리 후 한도가 복구된다")
    func operationCapacity() throws {
        var queue = LayoutWorkQueue()
        for _ in 0..<LayoutWorkQueue.operationLimit {
            try queue.enqueue(.operation { _ in })
        }
        #expect(throws: LayoutWorkQueue.QueueError.busy) { try queue.enqueue(.operation { _ in }) }
        try queue.enqueue(save(1, automatic: true))
        guard case .operation = queue.next() else {
            Issue.record("첫 조회 작업이 유지되어야 함")
            return
        }
        try queue.enqueue(.operation { _ in })
        try queue.enqueue(save(2, automatic: true))
        #expect(drain(&queue).suffix(3) == [1, -1, 2])
    }
}
