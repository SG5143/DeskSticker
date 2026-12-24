import Cocoa
import ServiceManagement

@MainActor
final class LoginManager: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let item = menu.items.first(where: { $0.action == #selector(toggleLogin) }) else { return }
        let state = SMAppService.mainApp.status
        item.state = state == .enabled ? .on : .off
        item.title = state == .requiresApproval ? "로그인 시 자동 실행 (승인 필요)" : "로그인 시 자동 실행"
    }
    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                if service.status != .requiresApproval { try service.register() }
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "자동 실행 설정을 변경하지 못했어요."
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "로그인 항목 열기")
            alert.addButton(withTitle: "닫기")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }
}
