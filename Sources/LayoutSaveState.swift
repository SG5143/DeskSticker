// 파일을 읽거나 새 목록을 적용하는 동안 기존 창 상태가 디스크에 기록되지 않도록 한다
struct LayoutSaveState {
    private enum Phase {
        case loading
        case ready
        case applying(deferred: StickerStore.SaveReason?)
    }

    private var phase: Phase = .loading
    private(set) var revision = 0

    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    mutating func beginLoading() {
        revision &+= 1
        phase = .loading
    }

    mutating func finishLoading() {
        phase = .ready
    }

    // 보류된 요청을 다시 제출할 때는 변경 번호를 올리지 않는다
    mutating func requestSave(_ reason: StickerStore.SaveReason) -> Bool {
        revision &+= 1
        switch phase {
        case .loading:
            return false
        case .ready:
            return true
        case .applying(let deferred):
            // 자동 저장이 나중에 와도 사용자가 되돌릴 직전 설정을 남긴다
            if deferred != .userChange { phase = .applying(deferred: reason) }
            return false
        }
    }

    mutating func beginApplying() {
        phase = .applying(deferred: nil)
    }

    mutating func finishApplying(replacedLayout: Bool) -> StickerStore.SaveReason? {
        guard case .applying(let deferred) = phase else { return nil }
        phase = .ready
        // 복구 성공 시 이전 창의 요청은 폐기하고, 삭제나 저장 실패 시 현재 목록으로 재개한다
        return replacedLayout ? nil : deferred
    }
}
