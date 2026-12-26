import Cocoa
import Metal

extension PlaybackStatus {
    var text: String {
        switch self {
        case .staticImage: "일반 이미지"
        case .measuring: "측정 중"
        case .playing(let fps): "재생 중 \(fps) FPS"
        case .paused(let reason): "\(reason) 0 FPS"
        case .waiting: "프레임 대기 중 0 FPS"
        case .decodingFailed: "디코딩 실패 0 FPS"
        case .unavailable: "미확인"
        }
    }

    @MainActor var color: NSColor {
        switch self {
        case .staticImage: .white
        case .measuring, .unavailable: .lightGray
        case .playing: .systemGreen
        case .paused, .waiting: .systemYellow
        case .decodingFailed: .systemRed
        }
    }
}

struct DebugSnapshot: Equatable {
    struct Row: Equatable {
        let name: String
        var status: PlaybackStatus
    }
    var cpu = ""
    var ram = ""
    var rows: [Row] = []
}

struct DebugHardware {
    let cpu: String
    let gpu: String

    init(model: String?, cores: Int32?, gpuName: String?) {
        gpu = gpuName.flatMap { $0.isEmpty ? nil : $0 } ?? "확인 불가"
        guard let model, !model.isEmpty else {
            cpu = "확인 불가"
            return
        }
        if let cores, cores > 0 {
            cpu = "\(model) (\(cores)코어)"
        } else {
            cpu = model
        }
    }

    static let current = DebugHardware(model: readModel(), cores: readCores(),
                                       gpuName: MTLCreateSystemDefaultDevice()?.name)

    private static func readModel() -> String? {
        var bytes = [CChar](repeating: 0, count: 256)
        var size = bytes.count
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0,
              size > 1, size <= bytes.count, bytes[size - 1] == 0 else { return nil }
        return bytes.withUnsafeBufferPointer { buffer in
            guard let address = buffer.baseAddress else { return nil }
            return String(validatingCString: address)
        }
    }

    private static func readCores() -> Int32? {
        var cores: Int32 = 0
        var size = MemoryLayout.size(ofValue: cores)
        guard sysctlbyname("hw.physicalcpu_max", &cores, &size, nil, 0) == 0 else { return nil }
        return cores
    }
}

final class DebugOverlay: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private var labels: [NSTextField] = []
    private var visibleCount = 0

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        contentView?.wantsLayer = true
        contentView?.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
        contentView?.layer?.cornerRadius = 10
    }

    func show(_ data: DebugSnapshot, in area: CGRect, page: Int) {
        let count = data.rows.count
        let lines = max(1, Int((area.height - 143) / 22))
        let columns = min(max(1, Int((area.width - 24) / 300)), max(1, (count + lines - 1) / lines))
        let capacity = lines * columns
        let pages = max(1, (count + capacity - 1) / capacity)
        let start = page % pages * capacity
        let height = 119 + min(lines, max(1, count)) * 22
        let rect = CGRect(
            x: area.minX + 12, 
            y: area.maxY - 12 - CGFloat(height),
            width: CGFloat(columns * 300), 
            height: CGFloat(height)
            )
        if frame != rect { setFrame(rect, display: false) }

        var used = 0
        func label(_ text: String, _ x: Int, _ y: Int, _ width: Int,
                   right: Bool = false, color: NSColor = .white) {
            if used == labels.count {
                let field = NSTextField(labelWithString: "")
                field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                field.lineBreakMode = .byTruncatingMiddle
                field.maximumNumberOfLines = 1
                contentView?.addSubview(field)
                labels.append(field)
            }
            let field = labels[used]
            if field.isHidden { field.isHidden = false }
            used += 1
            let bounds = CGRect(x: x, y: height - y - 18, width: width, height: 18)
            if field.frame != bounds { field.frame = bounds }
            if field.stringValue != text { field.stringValue = text }
            if field.textColor != color { field.textColor = color }
            let alignment: NSTextAlignment = right ? .right : .left
            if field.alignment != alignment { field.alignment = alignment }
        }

        label("CPU", 10, 10, 60)
        label(DebugHardware.current.cpu, 70, 10, 220, right: true)
        label("GPU", 10, 29, 60)
        label(DebugHardware.current.gpu, 70, 29, 220, right: true)
        label("CPU 사용", 10, 51, 80)
        label("\(data.cpu) (1코어 기준)", 90, 51, 200, right: true)
        label("RAM (RSS)", 10, 70, 80)
        label(data.ram, 90, 70, 200, right: true)
        label("스티커", 10, 93, 60, color: .lightGray)
        if pages > 1 { label("\(page % pages + 1) / \(pages)", 70, 93, 110, color: .lightGray) }
        label("\(count)개", 180, 93, 110, right: true)
        if count == 0 { label("등록된 스티커 없음", 10, 115, 280) }

        // 마지막 페이지가 짧아도 한 페이지 분량까지만 재사용한다
        let limit = used + min(count, capacity) * 3
        for (i, row) in data.rows.dropFirst(start).prefix(capacity).enumerated() {
            let x = 10 + i / lines * 300
            let y = 115 + i % lines * 22
            label("●", x, y, 18, color: row.status.color)
            label(row.name, x + 18, y, 118)
            label(row.status.text, x + 136, y, 144, right: true)
        }

        while labels.count > limit { labels.removeLast().removeFromSuperview() }
        let previous = min(visibleCount, labels.count)
        if used < previous {
            for field in labels[used..<previous] { field.isHidden = true }
        }
        visibleCount = used
        if !isVisible { orderFrontRegardless() }
    }
}
