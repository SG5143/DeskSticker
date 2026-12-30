import Cocoa

final class ItemSettings: SettingsPage, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Row {
        let entry: StickerEntry
        let name: String
    }

    private(set) var rows: [Row] = []
    let search = NSSearchField()
    let filter = NSSegmentedControl(labels: ["전체", "스티커", "오버레이"], trackingMode: .selectOne,
                                    target: nil, action: nil)
    let table = NSTableView()
    private let empty = NSTextField(labelWithString: "")
    private let addButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let bulk = NSPopUpButton(frame: .zero, pullsDown: true)
    private let activity = NSTextField(labelWithString: "")

    override func viewDidLoad() {
        super.viewDidLoad()
        heading("항목 관리")
        filter.selectedSegment = 0
        filter.target = self
        filter.action = #selector(filterChanged)
        search.placeholderString = "파일명 검색"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: SettingsLayout.minimumSearchWidth).isActive = true
        let toolbar = NSStackView(views: [filter, search])
        toolbar.spacing = SettingsLayout.controlSpacing
        add(toolbar)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.rowHeight = SettingsLayout.itemRowHeight
        table.selectionHighlightStyle = .none
        table.style = .plain
        table.intercellSpacing = .zero
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        add(scroll)
        empty.textColor = .secondaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -SettingsLayout.bottomPadding)
        ])

        addButton.addItem(withTitle: "＋ 추가")
        addButton.menu?.addImageActions(for: manager)
        bulk.addItem(withTitle: "전체 표시 유형")
        bulk.menu?.action("모두 스티커로 전환", self, #selector(allDesktop))
        bulk.menu?.action("모두 오버레이로 전환", self, #selector(allOverlay))
        activity.textColor = .secondaryLabelColor
        activity.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [addButton, activity, NSView(), bulk])
        footer.distribution = .fill
        footer.spacing = SettingsLayout.controlSpacing
        add(footer)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc private func filterChanged() { refresh() }

    override func refresh() {
        let entries = manager.windows.entries
        let stickers = entries.filter { $0.record.displayType == .desktop }.count
        filter.setLabel("전체 \(entries.count)", forSegment: 0)
        filter.setLabel("스티커 \(stickers)", forSegment: 1)
        filter.setLabel("오버레이 \(entries.count - stickers)", forSegment: 2)
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = filter.selectedSegment
        var counts: [String: Int] = [:]
        rows = entries.compactMap { entry in
            let file = URL(fileURLWithPath: entry.record.path, isDirectory: false).lastPathComponent
            counts[file, default: 0] += 1
            let number = counts[file] ?? 1
            guard selected == 0 || (selected == 1 ? DisplayType.desktop : .overlay) == entry.record.displayType,
                  query.isEmpty || file.localizedCaseInsensitiveContains(query) else { return nil }
            return Row(entry: entry, name: number == 1 ? file : "\(file) (\(number))")
        }
        empty.stringValue = entries.isEmpty ? "등록된 항목 없음" : "일치하는 항목 없음"
        empty.isHidden = !rows.isEmpty
        activity.stringValue = manager.activity ?? ""
        addButton.isEnabled = manager.ready && !manager.cleaning
        bulk.item(at: 0)?.title = "전체 \(entries.count)개 전환"
        bulk.isEnabled = manager.activity == nil && !entries.isEmpty
        #if DEBUG
        if isPreview { activity.stringValue = "" }
        #endif
        table.reloadData()
    }

    @objc private func allDesktop() { manager.setAllTypes(.desktop) }
    @objc private func allOverlay() { manager.setAllTypes(.overlay) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: ItemCell.key, owner: self) as? ItemCell ?? ItemCell()
        cell.separator.isHidden = row == 0
        cell.configure(rows[row], controller: self)
        return cell
    }

    func actions(for entry: StickerEntry) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if entry.view != nil {
            menu.action("크기 변경", self, #selector(resize))
            menu.items.last?.isEnabled = !entry.record.locked
        } else {
            menu.action("파일 다시 연결", self, #selector(reconnect))
        }
        menu.action("목록에서 삭제…", self, #selector(remove))
        for item in menu.items {
            item.representedObject = entry
            if manager.activity != nil { item.isEnabled = false }
        }
        return menu
    }

    private func target(_ sender: NSMenuItem) -> StickerEntry? {
        guard manager.activity == nil, let entry = sender.representedObject as? StickerEntry,
              manager.windows.entries.contains(where: { $0 === entry }) else { return nil }
        return entry
    }

    @objc func reconnect(_ sender: NSMenuItem) {
        if let entry = target(sender) { manager.reconnect(entry) }
    }

    @objc private func remove(_ sender: NSMenuItem) {
        if let entry = target(sender) { manager.confirmRemoval(entry) }
    }

    @objc private func resize(_ sender: NSMenuItem) {
        guard let entry = target(sender), entry.canEdit, let sticker = entry.view else { return }
        view.window?.close()
        if sticker.box.isHidden { sticker.editSize() }
    }
}

final class ItemCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("StickerRow")
    let separator = NSBox()
    private let preview = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let issue = NSTextField(labelWithString: "")
    let type = NSPopUpButton()
    let lock = NSButton()
    private let more = NSPopUpButton(frame: .zero, pullsDown: true)
    private weak var entry: StickerEntry?

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.animates = false
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        issue.textColor = .systemOrange
        issue.font = .systemFont(ofSize: SettingsLayout.subtitleSize)
        let titles = NSStackView(views: [name, issue])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = SettingsLayout.subtitleSpacing
        titles.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.widthAnchor.constraint(lessThanOrEqualTo: titles.widthAnchor).isActive = true
        type.addItems(withTitles: ["스티커", "오버레이"])
        type.target = self
        type.action = #selector(changeType)
        type.setAccessibilityLabel("표시 유형")
        lock.title = ""
        lock.bezelStyle = .accessoryBarAction
        lock.target = self
        lock.action = #selector(toggleLock)
        more.setAccessibilityLabel("항목 작업")
        let line = NSStackView(views: [preview, titles, type, lock, more])
        line.distribution = .fill
        line.spacing = SettingsLayout.controlSpacing
        for control in [type, lock, more] {
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsLayout.minimumControlHeight).isActive = true
        }
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: line.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: line.trailingAnchor),
            separator.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsLayout.itemPadding),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsLayout.itemPadding),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            preview.widthAnchor.constraint(equalToConstant: SettingsLayout.thumbnailSize),
            preview.heightAnchor.constraint(equalToConstant: SettingsLayout.thumbnailSize),
            type.widthAnchor.constraint(equalToConstant: SettingsLayout.typeWidth),
            lock.widthAnchor.constraint(equalToConstant: SettingsLayout.lockWidth),
            more.widthAnchor.constraint(equalToConstant: SettingsLayout.moreWidth)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: ItemSettings.Row, controller: ItemSettings) {
        let item = row.entry
        entry = item
        name.stringValue = row.name
        name.toolTip = row.name
        let busy = controller.manager.activity != nil
        issue.isHidden = item.view != nil
        issue.stringValue = controller.manager.restoring ? "불러오는 중…" : (item.unreadable ? "파일 읽기 실패" : "파일 없음")
        preview.image = item.view?.image ?? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        type.selectItem(at: item.record.displayType == .desktop ? 0 : 1)
        type.isEnabled = !busy && item.view != nil
        lock.isEnabled = type.isEnabled
        lock.image = NSImage(systemSymbolName: item.record.locked ? "lock.fill" : "lock.open", accessibilityDescription: nil)
        lock.toolTip = item.record.locked ? "위치와 크기 고정 해제" : "위치와 크기 고정"
        lock.setAccessibilityLabel(lock.toolTip)
        let menu = controller.actions(for: item)
        menu.insertItem(withTitle: "•••", action: nil, keyEquivalent: "", at: 0)
        more.menu = menu
        more.isEnabled = !busy
        #if DEBUG
        if controller.isPreview, let image = SettingsPreview.thumbnail(item) {
            preview.image = image
            issue.isHidden = true
        }
        #endif
    }

    @objc private func changeType() {
        guard let entry, type.indexOfSelectedItem != (entry.record.displayType == .desktop ? 0 : 1) else { return }
        entry.view?.switchDisplayType()
    }

    @objc private func toggleLock() { entry?.view?.lock() }
}
