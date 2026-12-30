import Cocoa
import ServiceManagement
import Testing
@testable import DeskStickerUI

extension WindowTests.SettingsWindowTests {
    @Test("로그인 승인 대기 중 중복 등록을 막고 창 복귀 시 승인과 권한 상태를 다시 읽는다")
    func approvalAndAccess() async throws {
        let session = try await StickerSession()
        defer { session.close() }
        let menu = session.menu()
        menu.openSettings()
        let controller = try #require(menu.settings)
        let page = try #require(controller.page as? GeneralSettings)
        let window = try #require(controller.window)
        let focus = Notification(name: NSWindow.didBecomeKeyNotification, object: window)
        var status = SMAppService.Status.notRegistered
        var trusted = false
        var actions: [String] = []
        page.login = LoginManager(
            status: { status },
            register: { actions.append("등록"); status = .requiresApproval },
            unregister: { actions.append("해제"); status = .notRegistered },
            openLoginItems: { actions.append("설정") }
        )
        page.hasAccessibilityAccess = { trusted }
        controller.windowDidBecomeKey(focus)
        #expect(page.toggle.state == .off && page.approval.isHidden)
        #expect(page.access.stringValue == "허용 안 됨")
        page.toggle.performClick(nil)
        #expect(page.toggle.state == .off && !page.approval.isHidden)
        page.toggle.performClick(nil)
        #expect(actions == ["등록", "설정", "설정"])

        status = .enabled
        trusted = true
        controller.windowDidBecomeKey(focus)
        #expect(page.toggle.state == .on && page.approval.isHidden)
        #expect(page.access.stringValue == "허용됨")
        trusted = false
        controller.windowDidBecomeKey(focus)
        #expect(page.access.stringValue == "허용 안 됨")
        #expect(page.toggle.state == .on)
        page.toggle.performClick(nil)
        #expect(page.toggle.state == .off && page.approval.isHidden)
        #expect(actions == ["등록", "설정", "설정", "해제"])
    }

    @Test("즉시 등록되거나 등록에 실패하면 승인 화면을 자동으로 열지 않는다")
    func loginRegistration() throws {
        var state = SMAppService.Status.notRegistered
        var login = LoginManager(
            status: { state },
            register: { state = .enabled },
            unregister: { state = .notRegistered },
            openLoginItems: { Issue.record("승인 화면이 열림") }
        )
        try login.applyToggle()
        #expect(state == .enabled)
        try login.applyToggle()
        #expect(state == .notRegistered)
        login.register = { throw CocoaError(.fileNoSuchFile) }
        #expect(throws: CocoaError.self) { try login.applyToggle() }
        #expect(state == .notRegistered)
    }
}
