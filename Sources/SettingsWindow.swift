import Cocoa

// 메뉴 막대 앱에는 기본 앱 메뉴가 없어 설정 창에서 닫기와 검색 편집 키를 처리한다
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": performClose(nil); return true
            case "q": NSApp.terminate(nil); return true
            case "a", "c", "v", "x":
                if let editor = firstResponder as? NSTextView {
                    switch event.charactersIgnoringModifiers {
                    case "a": editor.selectAll(nil)
                    case "c": editor.copy(nil)
                    case "v": editor.paste(nil)
                    default: editor.cut(nil)
                    }
                    return true
                }
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    typealias Section = SettingsContent.Section
    private let content: SettingsContent
    var page: SettingsPage? { content.page }

    init(manager: StickerManager, rememberFrame: Bool) {
        content = SettingsContent { $0.makePage(manager) }
        let window = SettingsWindow(contentRect: CGRect(origin: .zero, size: SettingsLayout.windowSize),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "DeskSticker 설정"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = content
        window.contentMinSize = SettingsLayout.minimumSize
        window.center()
        if rememberFrame { window.setFrameAutosaveName("DeskStickerSettings") }
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if page == nil { select(content.section) }
        else { refreshIfVisible() }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }

    func select(_ section: Section) { content.select(section) }

    func refreshIfVisible() {
        guard window?.isVisible == true, window?.isMiniaturized == false else { return }
        page?.refresh()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        (page as? GeneralSettings)?.refresh()
    }

    func windowDidDeminiaturize(_ notification: Notification) { refreshIfVisible() }
    func windowWillClose(_ notification: Notification) { content.discardPage() }
}

// 실제 창과 Canvas가 같은 사이드바와 본문을 사용한다
final class SettingsContent: NSSplitViewController, NSTableViewDelegate, NSTableViewDataSource {
    enum Section: String, CaseIterable {
        case general = "일반", items = "항목 관리", data = "데이터 관리", about = "앱 정보"
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .items: "square.stack.3d.up"
            case .data: "externaldrive"
            case .about: "info.circle"
            }
        }

        @MainActor
        func makePage(_ manager: StickerManager) -> SettingsPage {
            switch self {
            case .general: GeneralSettings(manager)
            case .items: ItemSettings(manager)
            case .data: DataSettings(manager)
            case .about: AboutSettings(manager)
            }
        }
    }

    private let detail = NSViewController()
    let navigation = NSTableView()
    private(set) var section = Section.general
    private(set) var page: SettingsPage?

    private let makePage: (Section) -> SettingsPage

    init(makePage: @escaping (Section) -> SettingsPage) {
        self.makePage = makePage
        super.init(nibName: nil, bundle: nil)
        splitView.isVertical = true
        let side = NSViewController()
        let background = NSVisualEffectView()
        background.material = .sidebar
        side.view = background
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: background.topAnchor, constant: SettingsLayout.sidebarTop),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
        navigation.headerView = nil
        navigation.style = .sourceList
        navigation.backgroundColor = .clear
        navigation.rowHeight = SettingsLayout.sidebarRowHeight
        navigation.allowsEmptySelection = false
        navigation.setAccessibilityLabel("설정 페이지")
        navigation.addTableColumn(NSTableColumn(identifier: .init("section")))
        navigation.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        navigation.dataSource = self
        scroll.documentView = navigation
        navigation.reloadData()
        navigation.delegate = self
        let sidebar = NSSplitViewItem(viewController: side)
        sidebar.canCollapse = false
        sidebar.minimumThickness = SettingsLayout.sidebarWidth
        sidebar.maximumThickness = SettingsLayout.sidebarWidth
        addSplitViewItem(sidebar)
        detail.view = NSView()
        addSplitViewItem(NSSplitViewItem(viewController: detail))
        view.frame = CGRect(origin: .zero, size: SettingsLayout.windowSize)
    }

    required init?(coder: NSCoder) { fatalError() }

    func numberOfRows(in tableView: NSTableView) -> Int { Section.allCases.count }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        Section.allCases[row].rawValue
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = Section.allCases[row]
        let cell = NSTableCellView()
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: SettingsLayout.sidebarIconSize, weight: .regular)
        let label = NSTextField(labelWithString: item.rawValue)
        label.font = .systemFont(ofSize: SettingsLayout.sidebarLabelSize)
        cell.imageView = icon
        cell.textField = label
        let line = NSStackView(views: [icon, label])
        line.spacing = SettingsLayout.controlSpacing
        line.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: SettingsLayout.controlSpacing),
            line.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: SettingsLayout.sidebarIconSize)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = navigation.selectedRow
        guard Section.allCases.indices.contains(row), Section.allCases[row] != section else { return }
        select(Section.allCases[row])
    }

    func select(_ next: Section) {
        guard page == nil || section != next else { return }
        section = next
        if let row = Section.allCases.firstIndex(of: next), navigation.selectedRow != row {
            navigation.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        discardPage()
        let controller = makePage(next)
        page = controller
        detail.addChild(controller)
        let view = controller.view
        view.translatesAutoresizingMaskIntoConstraints = false
        detail.view.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: detail.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: detail.view.trailingAnchor),
            view.topAnchor.constraint(equalTo: detail.view.topAnchor),
            view.bottomAnchor.constraint(equalTo: detail.view.bottomAnchor)
        ])
        controller.refresh()
    }

    func discardPage() {
        page?.stop()
        page?.view.removeFromSuperview()
        page?.removeFromParent()
        page = nil
    }
}

@MainActor
class SettingsPage: NSViewController {
    #if DEBUG
    var isPreview = false
    #endif
    let manager: StickerManager
    let stack = NSStackView()
    init(_ manager: StickerManager) {
        self.manager = manager
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SettingsLayout.sectionSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SettingsLayout.contentPadding),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SettingsLayout.contentPadding),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: SettingsLayout.contentPadding),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -SettingsLayout.bottomPadding)
        ])
    }

    func add(_ child: NSView) {
        stack.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    func heading(_ text: String) {
        let title = NSTextField(labelWithString: text)
        title.font = .systemFont(ofSize: SettingsLayout.headingSize, weight: .bold)
        add(title)
    }

    func row(_ title: String, _ controls: NSView...) {
        let label = NSTextField(labelWithString: title)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.lineBreakMode = .byTruncatingTail
        let spacer = NSView()
        let group = NSStackView(views: [label, spacer] + controls)
        group.distribution = .fill
        group.spacing = SettingsLayout.controlSpacing
        group.edgeInsets = SettingsLayout.rowInsets
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = SettingsLayout.cornerRadius
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        group.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(group)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(equalToConstant: SettingsLayout.rowHeight),
            group.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            group.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            group.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        add(box)
    }

    func refresh() {}
    func stop() {}
}
