import Cocoa

@MainActor
final class StickerManager: NSObject {
    let windows = StickerWindows()
    let store: StickerStore
    private let writer: LayoutWriter
    private let router = MouseEventRouter()
    var needsRightClickAccess: Bool { router.needsPermission }
    var onMenuChange: (() -> Void)?
    private(set) var recoveryMessage: String?
    private(set) var ready = false
    private(set) var restoring = false
    private(set) var imports = 0
    private(set) var cleaning = false
    private let loader = StickerImageLoader.shared

    private func pixelLimit(for record: Record?) -> Int {
        let rect = record?.rect ?? .zero
        let screen = NSScreen.screens.first { $0.frame.contains(rect.isEmpty ? NSEvent.mouseLocation : rect.origin) }
        let scale = screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let length = rect.isEmpty ? 156 : max(rect.width, rect.height)
        return Int(ceil(min(4096, length) * scale))
    }

    init(store: StickerStore = StickerStore()) {
        self.store = store
        writer = LayoutWriter(root: store.root)
        super.init()
        windows.owner = self
        router.onRoutingChange = { [weak self] in self?.onMenuChange?() }
    }

    func start() async throws {
        ready = false
        flushSaves()
        let restored = try await loader.initialLayout(root: store.root, origin: windows.nextOrigin())
        recoveryMessage = restored.message
        await apply(restored.layout)
    }

    private func apply(_ layout: Layout) async {
        restoring = true
        ready = false
        windows.replace(with: layout)

        // 읽지 못한 파일도 목록에 남겨 다시 연결할 수 있게 한다.
        ready = true
        refresh()
        for entry in windows.entries {
            let url = URL(fileURLWithPath: entry.record.path)
            do {
                let loaded = try await loader.load(url, maxPixel: pixelLimit(for: entry.record))
                windows.insert(entry.record, image: loaded.image, replacing: entry)
                router.update(windows.entries.compactMap { $0.panel })
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                entry.unreadable = true
            }
        }
        restoring = false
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

    func save(reason: StickerStore.SaveReason = .userChange) {
        guard ready else { return }
        writer.save(windows.layout, reason: reason) { [weak self] result in
            switch result {
            case .success(true): self?.onMenuChange?()
            case .success(false): break
            case .failure(let error): self?.report(error)
            }
        }
    }

    func flushSaves() { writer.flush() }

    func saveBeforeTermination() {
        flushSaves()
        guard ready else { return }
        do { try store.save(windows.layout, reason: .automatic) }
        catch { report(error) }
    }

    func remove(_ sticker: Sticker) {
        windows.remove(sticker)
        changed()
    }

    @objc func toggleLevel() {
        windows.toggleLevel()
        changed()
    }

    @objc func openFile() {
        guard ready, !cleaning else { return }
        let urls = ImagePicker.choose(multiple: true)
        guard !urls.isEmpty else { return }
        Task { @MainActor in await importFiles(urls) }
    }

    func importFiles(_ urls: [URL], replacing entry: StickerEntry? = nil) async {
        imports += 1
        onMenuChange?()
        defer {
            imports -= 1
            changed()
        }
        for url in urls {
            do {
                let loaded = try await loader.load(
                    url, archiveIn: store.root, maxPixel: pixelLimit(for: entry?.record))
                let record = entry?.record.replacingPath(with: loaded.path) ?? Record(
                    path: loaded.path, rect: CGRect(origin: windows.nextOrigin(), size: .zero),
                    locked: false, displayType: windows.defaultDisplayType)
                windows.insert(record, image: loaded.image, replacing: entry)
                refresh()
            } catch { report(error) }
        }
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
        flushSaves()
        try store.save(layout)
        windows.removeMissing(entry)
        refresh()
    }

    @objc func reconnect(_ sender: NSMenuItem) {
        guard !cleaning, let entry = sender.representedObject as? StickerEntry,
            entry.panel == nil, let url = ImagePicker.choose(multiple: false).first
        else { return }
        Task { @MainActor in await importFiles([url], replacing: entry) }
    }

    func report(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "스티커 파일이나 설정을 처리할 수 없어요."
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: "보관 폴더 열기")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(store.root) }
    }

    @objc func cleanUnusedImages() {
        guard ready, !restoring, imports == 0, !cleaning else { return }
        cleaning = true
        onMenuChange?()
        Task { @MainActor in
            defer {
                cleaning = false
                onMenuChange?()
            }
            do {
                let items = try await writer.perform { [displayed = windows.layout] store in
                    try store.unusedImages(displayed: displayed)
                }
                let alert = NSAlert()
                alert.informativeText = "현재 사용 중이거나 직전 설정과 백업에서 복구할 수 있는 이미지는 남겨 둡니다."
                guard !items.isEmpty else {
                    alert.messageText = "정리할 이미지가 없어요."
                    alert.runModal()
                    return
                }
                let bytes = items.reduce(Int64(0)) { $0 + Int64($1.bytes) }
                let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                alert.messageText = "사용하지 않는 이미지 \(items.count)개(\(size))를 휴지통으로 옮길까요?"
                alert.addButton(withTitle: "취소")
                alert.addButton(withTitle: "휴지통으로 이동")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                let result = try await writer.perform { [displayed = windows.layout] store in
                    try store.cleanImages(Set(items), displayed: displayed)
                }
                let done = NSAlert()
                done.messageText = "이미지 \(result.moved)개를 휴지통으로 옮겼어요."
                let skipped = items.count - result.moved - result.failed
                done.informativeText = "변경되어 제외한 파일 \(skipped)개 · 이동 실패 \(result.failed)개"
                done.runModal()
            } catch { report(error) }
        }
    }

    @objc func restorePrevious() {
        guard ready, !restoring, !cleaning, imports == 0 else { return }
        do {
            flushSaves()
            let layout = try store.read(store.previous)
            let alert = NSAlert()
            alert.messageText = "직전 설정으로 복구할까요?"
            alert.informativeText =
                "스티커 \(layout.records.count)개의 구성과 위치, 크기, 고정 상태를 복구합니다. 현재 설정은 직전 설정으로 남습니다."
            alert.addButton(withTitle: "복구")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            flushSaves()
            try store.save(layout)
            restoring = true
            ready = false
            Task { @MainActor in await apply(layout) }
        } catch { report(error) }
    }

}
