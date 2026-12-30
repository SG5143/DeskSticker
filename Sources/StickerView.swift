import Cocoa

final class Sticker: NSImageView {
    weak var owner: StickerManager?
    weak var entry: StickerEntry?
    var locked: Bool { entry?.record.locked == true }
    private var canEdit: Bool { owner?.ready == true && entry?.canEdit == true }
    let box = BoundingBoxView()
    private var animationURL: URL?
    private var maskTask: Task<Void, Never>?
    private var mask: AnimationMask?

    // 일부만 가려진 경우에만 여백을 확인하고 다음부터는 결과를 재사용한다.
    func animationMask() -> AnimationMask? {
        guard isAnimated, let animationURL else { return nil }
        if maskTask == nil {
            maskTask = Task(priority: .utility) { @MainActor [weak self] in
                let result = await AnimationMaskReader.shared.read(animationURL)
                guard !Task.isCancelled else { return }
                self?.mask = result
            }
        }
        return mask
    }

    private var originalFile: URL?
    private var displayedStillLimit = 0
    private(set) var resizeTask: Task<Void, Never>?
    private var frames: WebPFrames?
    private var timer: Timer?
    private(set) var originalSize = CGSize.zero
    private var pixelLimit = 0
    private var currentIndex = 0
    private var generation = 0
    var meter: FrameMeter?
    private(set) var isAnimated = false
    private(set) var decodingFailed = false
    private(set) var pauseReason: String? = "가려짐"
    private var playbackActive: Bool { pauseReason == nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // GIF는 화면에 그려질 때마다 프레임 수를 측정
        if frames == nil, let meter,
           let bitmap = image?.representations.first as? NSBitmapImageRep,
           let index = bitmap.value(forProperty: .currentFrame) as? Int {
            meter.recordGIF(index)
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    var start = CGPoint.zero
    var initial = CGRect.zero
    var corner: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? { optionsMenu() }

    func optionsMenu() -> NSMenu? {
        guard let owner, owner.ready, let entry else { return nil }
        let options = NSMenu()
        options.autoenablesItems = false
        options.addImageActions(for: owner)
        let type = entry.record.displayType.menuTitle
        options.action("\(type) 삭제하기", self, #selector(removeSticker))
        options.addItem(.separator())
        addDisplayActions(to: options)
        options.action("\(type) 크기 변경", self, #selector(editSize), checked: !box.isHidden)
        options.items.last?.isEnabled = !locked
        return options
    }

    func addDisplayActions(to menu: NSMenu) {
        guard let entry else { return }
        let overlay = entry.record.displayType == .overlay
        let target: DisplayType = overlay ? .desktop : .overlay
        menu.action("\(target.menuTitle)로 전환", self, #selector(switchDisplayType))
        menu.action("위치와 크기 고정", self, #selector(lock), checked: locked)
    }

    @objc func switchDisplayType() {
        guard let owner, owner.ready, let entry else { return }
        entry.setDisplayType(entry.record.displayType == .desktop ? .overlay : .desktop)
        owner.changed()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let options = menu(for: event) {
            NSMenu.popUpContextMenu(options, with: event, for: self)
        }
    }

    @objc func removeSticker() { owner?.remove(self) }

    @objc func lock() {
        guard let owner, owner.ready, let entry else { return }
        entry.toggleLock()
        owner.changed()
    }

    private var outsideMonitors: [Any] = []
    func finishEditing() {
        corner = nil
        box.isHidden = true
        outsideMonitors.forEach { NSEvent.removeMonitor($0) }
        outsideMonitors.removeAll()
    }

    private func beginEditing() {
        guard canEdit, box.isHidden else { return }
        box.isHidden = false
        box.needsDisplay = true
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // 다른 앱에서 발생한 클릭만 감지
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: clicks,
            handler: { [weak self] _ in
                self?.finishEditing()
            })
        {
            outsideMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: clicks,
            handler: { [weak self] event in
                if event.window !== self?.window { self?.finishEditing() }
                return event
            })
        {
            outsideMonitors.append(local)
        }
    }

    @objc func editSize() {
        guard canEdit else { return }
        if box.isHidden { beginEditing() } else { finishEditing() }
    }

    override func mouseDown(with event: NSEvent) {
        guard canEdit, let window else { return }
        start = NSEvent.mouseLocation
        initial = window.frame
        corner = nil
        if !box.isHidden {
            let p = convert(event.locationInWindow, from: nil)
            corner = box.corners.first { abs(p.x - $0.x) <= 14 && abs(p.y - $0.y) <= 14 }
            if corner != nil { return }
        }
        if event.clickCount == 2 {
            beginEditing()
            return
        }
        finishEditing()
        owner?.windows.beginUserDrag(self)
        window.performDrag(with: event)
    }

    func drag(to point: CGPoint) {
        guard canEdit, let corner else { return }
        let dx = point.x - start.x
        let dy = point.y - start.y
        let w = initial.width
        let h = initial.height
        let sx: CGFloat = corner.x == 0 ? -1 : 1
        let sy: CGFloat = corner.y == 0 ? -1 : 1
        let delta = (sx * dx * w + sy * dy * h) / (w * w + h * h)
        let scale = max(36 / max(w, h), min(4096 / max(w, h), 1 + delta))
        let width = w * scale
        let height = h * scale
        let x = initial.minX + (sx < 0 ? w - width : 0)
        let y = initial.minY + (sy < 0 ? h - height : 0)
        window?.setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
        box.needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if corner != nil { drag(to: NSEvent.mouseLocation) }
    }

    override func mouseUp(with event: NSEvent) {
        if corner != nil {
            corner = nil
            updateResolution()
            if window?.frame != initial { owner?.windows.rememberUserPlacement(self) }
        }
    }

    func configure(_ prepared: StickerImage, path: String) {
        maskTask?.cancel()
        maskTask = nil
        mask = nil
        animates = false
        animationURL = URL(fileURLWithPath: path)
        switch prepared {
        case let .webP(frames, size, first, limit):
            currentIndex = first.index
            pixelLimit = limit
            display(first.pixels, size: size)
            self.frames = frames
            originalSize = size
            isAnimated = frames.count > 1
        case let .still(pixels, size, limit):
            originalFile = URL(fileURLWithPath: path)
            displayedStillLimit = limit
            originalSize = size
            pixelLimit = limit
            display(pixels, size: CGSize(width: pixels.width, height: pixels.height))
        case let .standard(image, animated):
            originalSize = image.size
            isAnimated = animated
            self.image = image
        }
    }

    func setPlaybackPause(_ reason: String?) {
        let wasActive = playbackActive
        pauseReason = reason
        let active = playbackActive
        guard active != wasActive else { return }
        if active { meter?.reset() }
        if let frames {
            if active {
                if frames.count > 1 && image != nil { pixelLimit = 0 }
                updateResolution()
            } else if frames.count > 1 && image != nil {
                // 이미지 처리 중 재생이 멈추면 자동으로 다시 시작하지 않도록 처리
                cancelFrameRequest()
            }
        } else {
            animates = active
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if corner == nil { updateResolution() }
    }

    // 크기 조절이 끝나면 새 크기에 맞춰 이미지 처리
    func updateResolution() {
        guard let window, !bounds.isEmpty else { return }
        guard originalFile != nil || frames?.count == 1 || (frames != nil && playbackActive) else { return }
        let requested = ceil(max(bounds.width, bounds.height) * window.backingScaleFactor)
        let limit = Int(min(requested, max(originalSize.width, originalSize.height)))
        guard limit > 0, limit != pixelLimit else { return }
        pixelLimit = limit
        if let originalFile {
            // 처리 중에도 최신 목표만 갱신한다. 원래 크기로 돌아오면 기존 그림을 유지한다.
            guard resizeTask == nil, limit != displayedStillLimit else { return }
            resizeTask = Task { @MainActor [weak self] in
                defer { self?.resizeTask = nil }
                while let target = self?.pixelLimit, target != self?.displayedStillLimit, !Task.isCancelled {
                    let pixels = try? await StickerImageLoader.shared.resize(originalFile, limit: target)
                    guard !Task.isCancelled, let self else { return }
                    guard target == self.pixelLimit else { continue }
                    guard let pixels else { self.pixelLimit = 0; return }
                    self.display(pixels, size: self.bounds.size)
                    self.displayedStillLimit = target
                }
            }
            return
        }
        cancelFrameRequest()
        prepare(currentIndex, due: 0)
    }

    private func cancelFrameRequest() {
        generation += 1
        frames?.cancelPlayback()
        timer?.invalidate()
        timer = nil
    }

    // 스티커마다 다음 프레임 하나만 미리 준비
    private func prepare(_ index: Int, due: TimeInterval) {
        let revision = generation
        frames?.request(index, maxPixel: pixelLimit, advancing: due > 0, latestOnly: true) { [weak self] frame in
            guard let self, self.frames != nil, self.generation == revision else { return }
            guard let frame else {
                // 다음 그림을 찾지 못하면 마지막 화면과 실패 상태를 유지한다.
                self.decodingFailed = true
                self.meter?.reset()
                self.pixelLimit = 0
                return
            }
            let remaining = due - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 {
                self.present(frame, due: due)
                return
            }
            let next = Timer.onMain(every: remaining, repeats: false) { [weak self] in
                self?.present(frame, due: due)
            }
            self.timer = next
        }
    }

    private func display(_ pixels: CGImage, size: CGSize) {
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        bitmap.size = size
        let result = NSImage(size: size)
        result.addRepresentation(bitmap)
        image = result
    }

    private func present(_ frame: WebPFrames.Frame, due: TimeInterval) {
        guard let frames, playbackActive || image == nil || frames.count == 1 else { return }
        // 크기 변경으로 같은 그림을 다시 그린 경우는 재생으로 세지 않는다.
        if frame.index != currentIndex {
            decodingFailed = false
            meter?.record()
        }
        currentIndex = frame.index
        display(frame.pixels, size: bounds.size)
        if frames.count > 1 && playbackActive {
            let now = ProcessInfo.processInfo.systemUptime
            // 타이머의 작은 지연만 보정한다. 긴 정지나 디코딩 지연 뒤에는 몰아서 재생하지 않는다.
            let next = Self.nextDeadline(now: now, due: due, delay: frame.delay)
            prepare((frame.index + 1) % frames.count, due: next)
        }
    }

    static func nextDeadline(now: TimeInterval, due: TimeInterval, delay: TimeInterval) -> TimeInterval {
        let late = now - due
        return (due > 0 && late >= 0 && late <= delay * 0.1 ? due : now) + delay
    }

    func stop() {
        pauseReason = "종료"
        meter = nil
        animates = false
        cancelFrameRequest()
        resizeTask?.cancel()
        maskTask?.cancel()
        maskTask = nil
        mask = nil
        animationURL = nil
        frames = nil
    }

}
