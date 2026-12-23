import Cocoa
import ImageIO
import UniformTypeIdentifiers

final class Sticker: NSImageView {
    weak var owner: StickerManager?
    var locked = false {
        didSet { window?.ignoresMouseEvents = locked }
    }
    let box = BoundingBoxView()
    private var frames: WebPFrames?
    private var timer: Timer?
    private(set) var originalSize = CGSize.zero
    private var pixelLimit = 0
    private var currentIndex = 0
    private var generation = 0
    override var mouseDownCanMoveWindow: Bool { false }
    var start = CGPoint.zero
    var initial = CGRect.zero
    var corner: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? { optionsMenu() }

    func optionsMenu() -> NSMenu? {
        guard let owner else { return nil }
        let options = NSMenu()
        options.autoenablesItems = false
        options.action("스티커 추가하기", owner, #selector(StickerManager.openFile))
        options.action("스티커 삭제하기", self, #selector(removeSticker))
        options.action("스티커 크기변경", self, #selector(editSize), checked: !box.isHidden)
        options.items.last?.isEnabled = !locked
        options.action("스티커 고정하기", self, #selector(lock), checked: locked)
        return options
    }

    override func rightMouseDown(with event: NSEvent) {
        if let options = menu(for: event) {
            NSMenu.popUpContextMenu(options, with: event, for: self)
        }
    }

    @objc func removeSticker() { owner?.remove(self) }

    @objc func lock() {
        locked.toggle()
        if locked { finishEditing() }
        owner?.changed()
    }

    private var outsideMonitors: [Any] = []
    func finishEditing() {
        corner = nil
        box.isHidden = true
        outsideMonitors.forEach { NSEvent.removeMonitor($0) }
        outsideMonitors.removeAll()
    }

    private func beginEditing() {
        guard !locked, box.isHidden else { return }
        box.isHidden = false
        box.needsDisplay = true
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Global monitors only receive events sent to other apps.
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
        if box.isHidden { beginEditing() } else { finishEditing() }
    }

    override func mouseDown(with event: NSEvent) {
        guard !locked, let window else { return }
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
        window.performDrag(with: event)
    }

    func drag(to point: CGPoint) {
        let dx = point.x - start.x
        let dy = point.y - start.y
        guard !locked, let corner else { return }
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
            owner?.changed()
        }
    }

    func load(_ path: String) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
            return false
        }
        if let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.webP.identifier
        {
            guard CGImageSourceGetCount(source) > 0,
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
            else { return false }
            originalSize = NSSize(width: w, height: h)
            frames = WebPFrames(source)
            return true
        }
        guard let image = NSImage(data: data), image.isValid else { return false }
        originalSize = image.size
        self.image = image
        return true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if corner == nil { updateResolution() }
    }

    func updateResolution() {
        guard frames != nil, let window, !bounds.isEmpty else { return }
        let requested = ceil(max(bounds.width, bounds.height) * window.backingScaleFactor)
        let limit = Int(min(requested, max(originalSize.width, originalSize.height)))
        guard limit > 0, limit != pixelLimit else { return }
        pixelLimit = limit
        generation += 1
        timer?.invalidate()
        timer = nil
        prepare(currentIndex, due: 0)
    }

    // Keep only one pending frame per sticker, even when decoding falls behind.
    private func prepare(_ index: Int, due: TimeInterval) {
        let revision = generation
        frames?.request(index, maxPixel: pixelLimit) { [weak self] frame in
            guard let self, self.frames != nil, self.generation == revision else { return }
            let remaining = due - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 {
                self.present(frame, index)
                return
            }
            let next = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
                self?.present(frame, index)
            }
            self.timer = next
            RunLoop.main.add(next, forMode: .common)
        }
    }

    private func present(_ frame: WebPFrames.Frame, _ index: Int) {
        guard let frames else { return }
        currentIndex = index
        let representation = NSBitmapImageRep(cgImage: frame.pixels)
        representation.size = bounds.size
        let displayImage = NSImage(size: bounds.size)
        displayImage.addRepresentation(representation)
        image = displayImage
        if frames.count > 1 {
            prepare((index + 1) % frames.count, due: ProcessInfo.processInfo.systemUptime + frame.delay)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        frames = nil
    }

}
