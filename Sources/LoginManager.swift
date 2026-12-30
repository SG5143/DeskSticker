import Cocoa
import ServiceManagement

@MainActor
struct LoginManager {
    var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var register: () throws -> Void = { try SMAppService.mainApp.register() }
    var unregister: () throws -> Void = { try SMAppService.mainApp.unregister() }
    var openLoginItems: () -> Void = { SMAppService.openSystemSettingsLoginItems() }

    func applyToggle() throws {
        switch status() {
        case .enabled:
            try unregister()
        case .requiresApproval:
            openLoginItems()
        default:
            try register()
            if status() == .requiresApproval { openLoginItems() }
        }
    }

    func toggleLogin() {
        do {
            try applyToggle()
        } catch {
            let alert = NSAlert()
            alert.messageText = "자동 실행 설정을 변경하지 못했어요."
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "로그인 항목 열기")
            alert.addButton(withTitle: "닫기")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                openLoginItems()
            }
        }
    }
}
