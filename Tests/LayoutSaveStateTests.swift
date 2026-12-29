import Testing

@testable import DeskStickerUI

@Suite("설정 저장 상태")
struct LayoutSaveStateTests {
    @Test("초기 로딩과 다시 불러오기 중에는 저장을 막고 이전 변경 번호를 무효화한다")
    func loading() {
        var state = LayoutSaveState()
        #expect(!state.isReady)
        let initialSave = state.requestSave(.userChange)
        #expect(!initialSave)
        state.finishLoading()
        let readySave = state.requestSave(.automatic)
        #expect(readySave)
        let revision = state.revision
        state.beginLoading()
        #expect(state.revision != revision)
        let reloadSave = state.requestSave(.automatic)
        #expect(!reloadSave)
        state.finishLoading()
        #expect(state.isReady)
    }

    @Test("삭제나 저장 실패 이후에는 사용자 변경을 우선하고 한 번만 재개한다")
    func resumeOnce() {
        var state = LayoutSaveState()
        state.finishLoading()
        state.beginApplying()
        #expect(!state.isReady)
        let firstAutomatic = state.requestSave(.automatic)
        #expect(!firstAutomatic)
        let userChange = state.requestSave(.userChange)
        #expect(!userChange)
        let lastAutomatic = state.requestSave(.automatic)
        #expect(!lastAutomatic)
        let revision = state.revision
        let resumed = state.finishApplying(replacedLayout: false)
        #expect(resumed == .userChange)
        #expect(state.isReady)
        #expect(state.revision == revision)
        let repeated = state.finishApplying(replacedLayout: false)
        #expect(repeated == nil)
    }

    @Test("복구 성공 시 이전 목록의 요청을 버리고 다음 적용에는 영향을 주지 않는다")
    func replace() {
        var state = LayoutSaveState()
        state.finishLoading()
        state.beginApplying()
        let oldChange = state.requestSave(.userChange)
        #expect(!oldChange)
        let discarded = state.finishApplying(replacedLayout: true)
        #expect(discarded == nil)
        #expect(state.isReady)
        state.beginApplying()
        let newAutomatic = state.requestSave(.automatic)
        #expect(!newAutomatic)
        let resumed = state.finishApplying(replacedLayout: false)
        #expect(resumed == .automatic)
    }
}
