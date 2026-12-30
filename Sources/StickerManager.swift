import Cocoa

@MainActor
final class StickerManager: NSObject {
    let windows = StickerWindows()
    let store: StickerStore
    private let writer: LayoutWriter
    private struct SaveErrorKey: Equatable {
        let domain: String
        let code: Int
        let message: String

        init(_ error: Error) {
            let failure = error as NSError
            domain = failure.domain
            code = failure.code
            message = failure.localizedDescription
        }
    }

    private var lastSaveError: SaveErrorKey?
    var onSaveError: ((Error) -> Void)?
    private var saveState = LayoutSaveState()
    private let router = MouseEventRouter()
    var needsRightClickAccess: Bool { router.needsPermission }
    var onMenuChange: (() -> Void)?
    private(set) var recoveryMessage: String?
    var ready: Bool { saveState.isReady }
    private(set) var restoring = false
    private(set) var imports = 0
    private(set) var cleaning = false
    var activity: String? {
        if !ready { return "설정 적용 중…" }
        if restoring { return "설정 복구 중…" }
        if imports > 0 { return "이미지 추가 중…" }
        if cleaning { return "보관 이미지 정리 중…" }
        return nil
    }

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
        saveState.beginLoading()
        let (layout, message) = try await writer.performAfterPendingSaves { [origin = windows.nextOrigin()] store in
            let layout = try store.loadInitialLayout(defaultOrigin: origin)
            return (layout, store.recoveryMessage)
        }
        recoveryMessage = message
        windows.replace(with: layout)
        saveState.finishLoading()
        await loadWindows()
    }

    private func loadWindows() async {
        restoring = true

        // 읽지 못한 파일도 목록에 남겨 다시 연결할 수 있게 한다.
        refreshInputAndMenu()
        let entries = windows.entries
        var index = 0
        while index < entries.count {
            let entry = entries[index]
            index += 1
            guard index < entries.count else {
                await restoreWindow(entry)
                break
            }
            let next = entries[index]
            let url = URL(fileURLWithPath: next.record.path)
            let limit = pixelLimit(for: next.record)
            async let preview = StickerImageLoader.prefetchStill(url, maxPixel: limit)
            await restoreWindow(entry)
            if let still = await preview {
                windows.insert(next.record, image: .still(still.pixels, still.size, still.limit), replacing: next)
                router.update(windows.entries)
                index += 1
            }
        }
        restoring = false
        refreshInputAndMenu()
    }

    private func restoreWindow(_ entry: StickerEntry) async {
        let url = URL(fileURLWithPath: entry.record.path)
        do {
            let loaded = try await loader.load(url, maxPixel: pixelLimit(for: entry.record))
            windows.insert(entry.record, image: loaded.image, replacing: entry)
            router.update(windows.entries)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            entry.unreadable = true
        }
    }

    func refreshInputAndMenu() {
        router.update(windows.entries)
        onMenuChange?()
    }

    func changed() {
        save()
        refreshInputAndMenu()
    }

    func save(reason: StickerStore.SaveReason = .userChange) {
        guard saveState.requestSave(reason) else { return }
        enqueueSave(reason)
    }

    private func enqueueSave(_ reason: StickerStore.SaveReason) {
        writer.save(windows.layout, reason: reason) { [weak self] result in
            self?.handleSaveResult(result)
        }
    }

    func handleSaveResult(_ result: Result<StickerStore.SaveResult, Error>) {
        switch result {
        case .success(let saved):
            lastSaveError = nil
            if saved.createdPrevious { onMenuChange?() }
        case .failure(let error):
            let key = SaveErrorKey(error)
            guard lastSaveError != key else { return }
            lastSaveError = key
            if let onSaveError { onSaveError(error) } else { report(error) }
        }
    }

    func flushSaves() { writer.flush() }

    func saveBeforeTermination() {
        flushSaves()
        guard ready else { return }
        do { try store.save(windows.layout, reason: .automatic) }
        catch { handleSaveResult(.failure(error)) }
    }

    // 저장 결과가 확정되기 전에는 이전 창 목록을 다시 기록하지 않는다
    private func saveAndApply(_ layout: Layout, removing entry: StickerEntry? = nil) async throws {
        saveState.beginApplying()
        onMenuChange?()
        var replacedLayout = false
        defer {
            if let reason = saveState.finishApplying(replacedLayout: replacedLayout) {
                enqueueSave(reason)
            }
            refreshInputAndMenu()
        }
        _ = try await writer.performAfterPendingSaves { try $0.save(layout) }
        lastSaveError = nil
        if let entry {
            if let view = entry.view { windows.remove(view) } else { windows.removeMissing(entry) }
        } else {
            windows.replace(with: layout)
            replacedLayout = true
        }
    }

    func remove(_ sticker: Sticker) {
        guard ready else { return }
        windows.remove(sticker)
        changed()
    }

    @objc func toggleLevel() {
        guard ready else { return }
        windows.toggleLevel()
        changed()
    }

    func setAllTypes(_ type: DisplayType) {
        guard activity == nil else { return }
        windows.setAllTypes(type)
        changed()
    }

    @objc func openFile() { chooseImages(for: .desktop) }
    @objc func openOverlay() { chooseImages(for: .overlay) }

    private func chooseImages(for type: DisplayType) {
        guard ready, !cleaning else { return }
        let urls = ImagePicker.choose(multiple: true)
        guard !urls.isEmpty else { return }
        Task { @MainActor in await importFiles(urls, displayType: type) }
    }

    func importFiles(_ urls: [URL], replacing entry: StickerEntry? = nil,
                     displayType: DisplayType? = nil) async {
        guard ready else { return }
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
                    locked: false, displayType: displayType ?? windows.defaultDisplayType)
                windows.insert(record, image: loaded.image, replacing: entry)
                refreshInputAndMenu()
            } catch { report(error) }
        }
    }

    func confirmRemoval(_ entry: StickerEntry) {
        guard activity == nil, windows.entries.contains(where: { $0 === entry }) else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(entry.name)’ 항목을 목록에서 삭제할까요?"
        alert.informativeText = "아래 경로의 등록 정보만 제거합니다. 이미지 파일은 삭제하지 않습니다.\n\n\(entry.record.path)"
        alert.addButton(withTitle: "삭제")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do { try await removeFromList(entry) } catch { handleSaveResult(.failure(error)) }
        }
    }

    func removeMissing(_ entry: StickerEntry) async throws {
        guard entry.panel == nil else { return }
        try await removeFromList(entry)
    }

    func removeFromList(_ entry: StickerEntry) async throws {
        guard activity == nil,
            let index = windows.entries.firstIndex(where: { $0 === entry }) else { return }
        var layout = windows.layout
        layout.records.remove(at: index)
        try await saveAndApply(layout, removing: entry)
    }

    func reconnect(_ entry: StickerEntry) {
        guard activity == nil, windows.entries.contains(where: { $0 === entry }),
            entry.panel == nil, let url = ImagePicker.choose(multiple: false).first
        else { return }
        Task { @MainActor in await importFiles([url], replacing: entry) }
    }

    func report(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "스티커 파일이나 설정을 처리할 수 없어요."
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: "폴더열기")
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
                let items = try await writer.performAfterPendingSaves { [displayed = windows.layout] store in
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
                let result = try await writer.performAfterPendingSaves { [displayed = windows.layout] store in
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
        Task {
            do {
                try await restorePreviousLayout { layout in
                    let alert = NSAlert()
                    alert.messageText = "직전 설정으로 복구할까요?"
                    alert.informativeText =
                        "스티커 \(layout.records.count)개의 구성과 위치, 크기, 고정 상태를 복구합니다. 현재 설정은 직전 설정으로 남습니다."
                    alert.addButton(withTitle: "복구")
                    alert.addButton(withTitle: "취소")
                    return alert.runModal() == .alertFirstButtonReturn
                }
            } catch { report(error) }
        }
    }

    func restorePreviousLayout(confirm: (Layout) -> Bool) async throws {
        guard ready, !restoring, !cleaning, imports == 0, !windows.editingPlacement else { return }
        let revision = saveState.revision
        restoring = true
        onMenuChange?()
        defer {
            restoring = false
            onMenuChange?()
        }
        let layout = try await writer.performAfterPendingSaves { try $0.read($0.previous) }
        // 조회 중이나 확인 창이 열린 사이에 변경된 항목을 덮어쓰지 않는다
        func unchanged() -> Bool {
            revision == saveState.revision && imports == 0 && !windows.editingPlacement
        }
        guard unchanged(), confirm(layout), unchanged() else { return }
        try await saveAndApply(layout)
        await loadWindows()
    }
}
