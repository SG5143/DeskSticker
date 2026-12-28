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
final class StatusMenu: NSObject {
    let debug = PlaybackDebug()
    private let manager: StickerManager
    private(set) var settings: SettingsWindowController?
    private let rememberFrame: Bool
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let progress = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    init(manager: StickerManager, rememberFrame: Bool = true) {
        self.manager = manager
        self.rememberFrame = rememberFrame
        super.init()
        status.button?.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "DeskSticker")
        status.button?.toolTip = "DeskSticker"
        let menu = NSMenu()
        menu.autoenablesItems = false
        progress.isEnabled = false
        menu.addItem(progress)
        menu.addImageActions(for: manager)
        menu.addItem(.separator())
        menu.addItem(withTitle: "설정…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.action("디버그 모드", self, #selector(toggleDebug))
        menu.addItem(.separator())
        menu.addItem(withTitle: "종료", action: #selector(quit), keyEquivalent: "q").target = self
        status.menu = menu
        refresh()
        manager.onMenuChange = { [weak self] in self?.refresh() }
    }

    private func refresh() {
        let message = manager.activity
        progress.isHidden = message == nil
        progress.title = message ?? ""
        for item in status.menu?.items ?? [] where item.target === manager {
            item.isEnabled = manager.ready && !manager.cleaning
        }
        debug.refresh()
        settings?.refreshIfVisible()
    }

    @objc func openSettings() {
        if settings == nil {
            settings = SettingsWindowController(manager: manager, rememberFrame: rememberFrame)
        }
        settings?.present()
    }

    @objc func toggleDebug() {
        debug.toggle(manager.windows)
        let item = status.menu?.items.first { $0.action == #selector(toggleDebug) }
        item?.state = debug.enabled ? .on : .off
    }

    @objc func quit() { NSApp.terminate(nil) }
}
