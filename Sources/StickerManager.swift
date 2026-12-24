import Cocoa

final class StickerManager: NSObject {
    let windows = StickerWindows()
    let store: StickerStore
    private let router = MouseEventRouter()
    var needsRightClickAccess: Bool { router.needsPermission }
    var onMenuChange: (() -> Void)?
    private var ready = false

    init(store: StickerStore = StickerStore()) {
        self.store = store
        super.init()
        windows.owner = self
        router.onRoutingChange = { [weak self] in self?.onMenuChange?() }
    }

    func start() throws {
        apply(try store.loadInitialLayout(defaultOrigin: windows.nextOrigin()))
    }

    private func apply(_ layout: Layout) {
        ready = false
        windows.replace(with: layout)
        ready = true
        refresh()
    }

    private func refresh() {
        router.update(windows.entries.compactMap { $0.panel })
        onMenuChange?()
    }

    func changed() {
        save()
        refresh()
    }

    func save() {
        guard ready else { return }
        do {
            let hadPrevious = store.hasPrevious
            try store.save(windows.layout)
            if !hadPrevious && store.hasPrevious { onMenuChange?() }
        } catch { report(error) }
    }

    func remove(_ sticker: Sticker) {
        windows.remove(sticker)
        changed()
    }

    @objc func toggleLevel() {
        windows.floating.toggle()
        changed()
    }

    @objc func openFile() {
        for url in ImagePicker.choose(multiple: true) {
            do {
                let path = try store.archive(url)
                try windows.insert(
                    Record(path: path, rect: CGRect(origin: windows.nextOrigin(), size: .zero), locked: false)
                )
            } catch { report(error) }
        }
        changed()
    }

    @objc func confirmRemoval(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? StickerEntry, entry.panel == nil else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(entry.name)’ 항목을 목록에서 삭제할까요?"
        alert.informativeText = "아래 경로의 등록 정보만 제거합니다. 이미지 파일은 삭제하지 않습니다.\n\n\(entry.record.path)"
        alert.addButton(withTitle: "삭제")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try removeMissing(entry) } catch { report(error) }
    }

    func removeMissing(_ entry: StickerEntry) throws {
        guard entry.panel == nil, let index = windows.entries.firstIndex(where: { $0 === entry }) else { return }
        var layout = windows.layout
        layout.records.remove(at: index)
        try store.save(layout)
        windows.removeMissing(entry)
        refresh()
    }

    @objc func reconnect(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? StickerEntry,
            entry.panel == nil, let url = ImagePicker.choose(multiple: false).first
        else { return }
        do {
            let path = try store.archive(url)
            let record = Record(path: path, rect: entry.record.rect, locked: entry.record.locked, preferred: entry.record.preferred)
            try windows.insert(record, replacing: entry)
            changed()
        } catch { report(error) }
    }

    func report(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "스티커 파일이나 설정을 처리할 수 없어요."
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: "보관 폴더 열기")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(store.root) }
    }

    @objc func restorePrevious() {
        do {
            let layout = try store.read(store.previous)
            let alert = NSAlert()
            alert.messageText = "직전 설정으로 복구할까요?"
            alert.informativeText =
                "스티커 \(layout.records.count)개의 구성과 위치, 크기, 고정 상태를 복구합니다. 현재 설정은 직전 설정으로 남습니다."
            alert.addButton(withTitle: "복구")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            try store.save(layout)
            apply(layout)
        } catch { report(error) }
    }

}
