#if DEBUG
import Cocoa

@MainActor
enum SettingsPreview {
    static func full() -> SettingsContent {
        let content = SettingsContent(makePage: makePage)
        content.select(.items)
        return content
    }

    static func page(_ section: SettingsContent.Section) -> SettingsPage {
        let page = makePage(section)
        page.view.setFrameSize(SettingsLayout.pageSize)
        page.refresh()
        return page
    }

    private static func makePage(_ section: SettingsContent.Section) -> SettingsPage {
        // 저장소를 시작하지 않고 메모리에만 예시 목록을 구성한다
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStickerPreview-\(UUID())")
        let manager = StickerManager(store: StickerStore(root: root))
        let records = [
            Record(path: "복심이.png", rect: .zero, locked: false),
            Record(path: "복심이.png", rect: .zero, locked: true),
            Record(path: "디자인 참고 이미지.png", rect: .zero, locked: true, displayType: .overlay),
            Record(path: "이동된 파일.gif", rect: .zero, locked: false)
        ].map { $0.replacingPath(with: root.appendingPathComponent($0.path).path) }
        manager.windows.replace(with: Layout(records: records, floating: false))
        let page = section.makePage(manager)
        page.isPreview = true
        if section != .items { disconnectActions(page.view) }
        return page
    }

    private static func disconnectActions(_ view: NSView) {
        if let control = view as? NSControl { control.action = nil }
        for child in view.subviews { disconnectActions(child) }
    }

    static func thumbnail(_ entry: StickerEntry) -> NSImage? {
        guard entry.record.path.hasSuffix(".png") else { return nil }
        let symbol = entry.record.displayType == .desktop ? "pawprint.fill" : "photo"
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
}
#endif
