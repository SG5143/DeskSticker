import Cocoa

extension DisplayType {
    var menuTitle: String {
        switch self {
        case .desktop: return "스티커"
        case .overlay: return "오버레이"
        }
    }
}

extension NSMenu {
    func addImageActions(for manager: StickerManager) {
        action("\(DisplayType.desktop.menuTitle) 추가하기", manager, #selector(StickerManager.openFile))
        action("\(DisplayType.overlay.menuTitle) 추가하기", manager, #selector(StickerManager.openOverlay))
    }

    func action(_ title: String, _ target: AnyObject, _ selector: Selector, checked: Bool = false) {
        let entry = addItem(withTitle: title, action: selector, keyEquivalent: "")
        entry.target = target
        entry.state = checked ? .on : .off
    }
}

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let debug = PlaybackDebug()
    private let login = LoginManager()
    private let manager: StickerManager
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(manager: StickerManager) {
        self.manager = manager
        super.init()
        status.button?.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "DeskSticker")
        status.button?.toolTip = "DeskSticker"
        refresh()

        manager.onMenuChange = { [weak self] in self?.refresh() }
    }

    private func refresh() {
        let menu = NSMenu()
        guard manager.ready else {
            menu.addItem(withTitle: "설정 불러오는 중", action: nil, keyEquivalent: "")
            menu.action("종료", self, #selector(quit))
            status.menu = menu
            return
        }

        if manager.restoring || manager.imports > 0 {
            menu.addItem(withTitle: "스티커 불러오는 중", action: nil, keyEquivalent: "")
        }

        if manager.cleaning {
            menu.addItem(withTitle: "보관 이미지 정리 중", action: nil, keyEquivalent: "")
        } else {
            menu.addImageActions(for: manager)
        }

        let items = NSMenu(title: "항목 관리")
        for (index, entry) in manager.windows.entries.enumerated() {
            guard let view = entry.view else { continue }
            let type = entry.record.displayType.menuTitle
            let title = "\(index + 1). \(entry.name) (\(type))"
            let item = items.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let actions = NSMenu(title: title)
            view.addDisplayActions(to: actions)
            item.submenu = actions
        }
        if !items.items.isEmpty {
            items.addItem(.separator())
            let bulk = "모두 \(manager.windows.nextBulkType.menuTitle)로 전환"
            items.action(bulk, manager, #selector(StickerManager.toggleLevel))
            menu.addItem(withTitle: items.title, action: nil, keyEquivalent: "").submenu = items
        }

        menu.action("로그인 시 자동 실행", login, #selector(LoginManager.toggleLogin))

        if manager.needsRightClickAccess {
            menu.action("고정 항목 우클릭 허용하기", self, #selector(openAccessibility))
        }

        if manager.recoveryMessage != nil {
            menu.action("설정 복구 결과 보기", self, #selector(showRecovery))
        }

        if !manager.restoring, !manager.cleaning, manager.imports == 0 {
            if manager.store.hasPrevious {
                menu.action("직전 설정 복구", manager, #selector(StickerManager.restorePrevious))
            }
            menu.action("사용하지 않는 이미지 정리", manager, #selector(StickerManager.cleanUnusedImages))
        }

        for entry in manager.windows.entries where !manager.restoring && !manager.cleaning && entry.panel == nil {
            let reason = entry.unreadable ? "파일 읽기 실패" : "파일 없음"
            let title = "\(reason) · \(entry.name)"
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.toolTip = entry.record.path
            let choices = NSMenu(title: title)
            choices.action("파일 다시 연결", manager, #selector(StickerManager.reconnect(_:)))
            choices.action("목록에서 삭제", manager, #selector(StickerManager.confirmRemoval(_:)))
            for choice in choices.items { choice.representedObject = entry }
            item.submenu = choices
        }

        menu.delegate = self
        login.menuNeedsUpdate(menu)

        menu.addItem(.separator())
        menu.action("디버그 모드", self, #selector(toggleDebug), checked: debug.enabled)
        debug.refresh()

        menu.addItem(.separator())
        menu.action("종료", self, #selector(quit))
        status.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        login.menuNeedsUpdate(menu)
    }

    @objc func toggleDebug() {
        debug.toggle(manager.windows)
        let item = status.menu?.items.first { $0.action == #selector(toggleDebug) }
        item?.state = debug.enabled ? .on : .off
    }

    @objc private func showRecovery() {
        guard let message = manager.recoveryMessage else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "손상된 설정 파일은 보관 폴더에서 확인할 수 있습니다."
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: "보관 폴더 열기")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(manager.store.root) }
    }

    @objc private func openAccessibility() {
        let alert = NSAlert()
        alert.messageText = "고정된 스티커와 오버레이에서 우클릭 메뉴를 사용하려면 손쉬운 사용 권한이 필요합니다."
        alert.informativeText = "시스템 설정에서 DeskSticker를 허용해 주세요. 권한 없이도 메뉴 막대의 항목 관리에서 고정을 해제할 수 있습니다."
        alert.addButton(withTitle: "시스템 설정 열기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if !AXIsProcessTrusted() {
            // macOS의 kAXTrustedCheckOptionPrompt 값만 사용해 공유 변수 접근을 피한다.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func quit() { NSApp.terminate(nil) }

}
