import Cocoa

struct WindowCoverage {
    let number: Int
    let bounds: CGRect
    let canCover: Bool

    // 창 순서와 위치만 사용하고 화면 내용은 읽지 않는다.
    static func snapshot() -> [WindowCoverage] {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        let pid = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let data = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: data) else { return nil }
            let layer = info[kCGWindowLayer as String] as? Int
            let alpha = info[kCGWindowAlpha as String] as? Double
            let owner = info[kCGWindowOwnerPID as String] as? Int32
            let covers = owner != nil && owner != pid && layer == 0 && alpha == 1
            return WindowCoverage(number: number, bounds: bounds, canCover: covers)
        }
    }

    // 앞에 있는 일반 창들이 스티커를 빈틈없이 덮었는지 확인한다.
    static func covered(_ number: Int, in windows: [WindowCoverage],
                        mask: () -> AnimationMask? = { nil }) -> Bool {
        guard let index = windows.firstIndex(where: { $0.number == number }) else { return false }
        let frame = windows[index].bounds
        var remaining = [frame]
        for window in windows[..<index] where window.canCover {
            remaining = remaining.flatMap { area -> [CGRect] in
                let overlap = area.intersection(window.bounds)
                guard !overlap.isEmpty else { return [area] }
                if overlap == area { return [] }
                return [
                    CGRect(x: area.minX, y: area.minY, width: area.width, height: overlap.minY - area.minY),
                    CGRect(x: area.minX, y: overlap.maxY, width: area.width, height: area.maxY - overlap.maxY),
                    CGRect(x: area.minX, y: overlap.minY, width: overlap.minX - area.minX, height: overlap.height),
                    CGRect(x: overlap.maxX, y: overlap.minY, width: area.maxX - overlap.maxX, height: overlap.height)
                ].filter { !$0.isEmpty }
            }
            if remaining.isEmpty { return true }
        }
        guard remaining != [frame], let mask = mask() else { return false }
        return !remaining.contains { mask.intersects($0, in: frame) }
    }
}
