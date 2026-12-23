import Cocoa

extension NSMenu {
    func action(_ title: String, _ target: AnyObject, _ selector: Selector, checked: Bool = false) {
        let entry = addItem(withTitle: title, action: selector, keyEquivalent: "")
        entry.target = target
        entry.state = checked ? .on : .off
    }
}

final class StatusMenu: NSObject {
    private let login = LoginManager()
    private let manager: StickerManager
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(manager: StickerManager) {
        self.manager = manager
        super.init()
        status.button?.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "바탕화면 스티커")
        status.button?.toolTip = "DeskSticker"
        refresh()

        manager.onMenuChange = { [weak self] in self?.refresh() }
    }
    private func refresh() {
        let menu = NSMenu()
        menu.action("스티커 추가하기", manager, #selector(StickerManager.openFile))
        menu.action(
            "다른 창 위에 표시", manager, #selector(StickerManager.toggleLevel), checked: manager.windows.floating)
        menu.action("로그인 시 자동 실행", login, #selector(LoginManager.toggleLogin))
        if manager.store.hasPrevious {
            menu.action("직전 설정 복구…", manager, #selector(StickerManager.restorePrevious))
        }
        for entry in manager.windows.entries where entry.panel == nil {
            menu.action("파일 다시 연결 (\(entry.name))…", manager, #selector(StickerManager.reconnect(_:)))
            menu.items.last?.representedObject = entry
        }
        for entry in manager.windows.entries {
            if let sticker = entry.view, sticker.locked {
                menu.action("고정해제 (\(entry.name))", sticker, #selector(Sticker.lock))
            }
        }
        menu.delegate = login
        login.menuNeedsUpdate(menu)
        menu.addItem(.separator())
        menu.action("종료", self, #selector(quit))
        status.menu = menu
    }
    @objc func quit() { NSApp.terminate(nil) }
}
