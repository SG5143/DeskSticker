import Cocoa
import Testing

@testable import DeskStickerUI

// 창이 서로 가리지 않도록 화면을 사용하는 테스트만 순서대로 실행
@Suite("스티커 창", .serialized)
enum WindowTests {}

@MainActor
final class StickerSession {
    // SwiftPM에서도 창 가림과 GIF 재생 이벤트를 받도록 앱 실행 루프를 한 번 시작
    private static let launch: Void = {
        _ = NSApplication.shared
        _ = Timer.onMain(every: 0.001, repeats: false, mode: .default) {
            NSApp.run()
        }
    }()
    let env: TestEnvironment
    let manager: StickerManager
    let rect: CGRect
    var windows: StickerWindows { manager.windows }
    var store: StickerStore { env.store }
    private var statusMenu: StatusMenu?

    init() async throws {
        _ = Self.launch

        let screen = try #require(NSScreen.main)
        rect = CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 80, height: 80)
        env = try TestEnvironment()
        manager = StickerManager(store: env.store)
        try store.save(Layout(records: [], floating: true))
        try await manager.start()
    }

    func close() {
        manager.flushSaves()
        statusMenu?.settings?.close()
        if let statusMenu { NSStatusBar.system.removeStatusItem(statusMenu.status) }
        statusMenu = nil
        windows.replace(with: Layout(records: [], floating: false))
    }

    func menu() -> StatusMenu {
        if let statusMenu { return statusMenu }
        let menu = StatusMenu(manager: manager, rememberFrame: false)
        statusMenu = menu
        return menu
    }

    func itemSettings() throws -> ItemSettings {
        let status = menu()
        status.openSettings()
        status.settings?.select(.items)
        return try #require(status.settings?.page as? ItemSettings)
    }

    func add(_ file: URL? = nil, displayType: DisplayType = .desktop) throws -> Sticker {
        let url = try file ?? StickerFactory.png(in: env.root)
        let path = try store.archive(url)
        let area = rect.offsetBy(dx: -110 * CGFloat(windows.entries.count), dy: 0)
        let image = try StickerImage(data: Data(contentsOf: url))
        let record = Record(path: path, rect: area, locked: false, displayType: displayType)
        windows.insert(record, image: image)
        manager.changed()
        return try #require(windows.entries.last?.view)
    }

    func addMissing() throws -> StickerEntry {
        var layout = windows.layout
        layout.records.append(env.item)
        windows.replace(with: layout)
        manager.changed()
        let entry = try #require(windows.entries.last)
        try #require(entry.panel == nil)
        return entry
    }

    func cover(_ view: Sticker) throws -> NSPanel {
        let window = try #require(view.window)
        let cover = NSPanel(
            contentRect: window.frame.insetBy(dx: -20, dy: -20), styleMask: .borderless, backing: .buffered,
            defer: false)
        cover.isOpaque = true
        cover.backgroundColor = .windowBackgroundColor
        cover.hidesOnDeactivate = false
        cover.level = .modalPanel
        cover.orderFrontRegardless()
        return cover
    }
}

@MainActor
func waitFor(
    _ description: String, sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + .seconds(4)
    while !condition() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(condition(), Comment(rawValue: description), sourceLocation: sourceLocation)
}
