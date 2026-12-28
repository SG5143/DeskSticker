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
    }

    private let manager: StickerManager
    private let detail = NSViewController()
    private var buttons: [NSButton] = []
    private(set) var section = Section.general
    private(set) var page: SettingsPage?

    init(manager: StickerManager, rememberFrame: Bool) {
        self.manager = manager
        let window = SettingsWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 520),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "DeskSticker 설정"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        let side = NSViewController()
        side.view = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        side.view.addSubview(stack)
        for (index, item) in Section.allCases.enumerated() {
            let button = NSButton(title: item.rawValue, target: self, action: #selector(selectSection))
            button.tag = index
            button.image = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.contentTintColor = .labelColor
            button.alignment = .left
            button.bezelStyle = .regularSquare
            button.isBordered = false
            button.setButtonType(.momentaryPushIn)
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
            buttons.append(button)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: side.view.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: side.view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: side.view.trailingAnchor, constant: -12)
        ])
        let sidebar = NSSplitViewItem(viewController: side)
        sidebar.canCollapse = false
        sidebar.minimumThickness = 170
        sidebar.maximumThickness = 170
        split.addSplitViewItem(sidebar)
        detail.view = NSView()
        split.addSplitViewItem(NSSplitViewItem(viewController: detail))
        split.view.frame = CGRect(x: 0, y: 0, width: 760, height: 520)
        window.contentViewController = split
        window.contentMinSize = CGSize(width: 680, height: 440)
        window.center()
        if rememberFrame { window.setFrameAutosaveName("DeskStickerSettings") }
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if page == nil { select(section) }
        else { refreshIfVisible() }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func selectSection(_ sender: NSButton) {
        select(Section.allCases[sender.tag])
    }

    func select(_ next: Section) {
        guard page == nil || section != next else { return }
        section = next
        for button in buttons {
            let selected = button.title == next.rawValue
            button.setAccessibilityValue(selected ? "선택됨" : "")
            button.layer?.backgroundColor = selected ? NSColor.controlAccentColor.cgColor : nil
            button.contentTintColor = selected ? .white : .labelColor
        }
        discardPage()
        let controller: SettingsPage
        switch next {
        case .general: controller = GeneralSettings(manager)
        case .items: controller = ItemSettings(manager)
        case .data: controller = DataSettings(manager)
        case .about: controller = AboutSettings(manager)
        }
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

    private func discardPage() {
        page?.stop()
        page?.view.removeFromSuperview()
        page?.removeFromParent()
        page = nil
    }

    func refreshIfVisible() {
        guard window?.isVisible == true, window?.isMiniaturized == false else { return }
        page?.refresh()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        (page as? GeneralSettings)?.refresh()
    }

    func windowDidDeminiaturize(_ notification: Notification) { refreshIfVisible() }
    func windowWillClose(_ notification: Notification) { discardPage() }
}

@MainActor
class SettingsPage: NSViewController {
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
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20)
        ])
    }

    func add(_ child: NSView) {
        stack.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    func heading(_ text: String) {
        let title = NSTextField(labelWithString: text)
        title.font = .systemFont(ofSize: 21, weight: .bold)
        add(title)
    }

    func row(_ title: String, _ controls: NSView...) {
        let label = NSTextField(labelWithString: title)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.lineBreakMode = .byTruncatingTail
        let spacer = NSView()
        let group = NSStackView(views: [label, spacer] + controls)
        group.distribution = .fill
        group.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 9
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        group.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(group)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(equalToConstant: 50),
            group.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            group.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            group.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        add(box)
    }

    func refresh() {}
    func stop() {}
}
