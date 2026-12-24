import Cocoa

struct StickerDisplay {
    let id: String
    let frame: CGRect
    let visible: CGRect

    @MainActor static var connected: [StickerDisplay] {
        NSScreen.screens.compactMap { screen in
            guard
                let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                !screen.visibleFrame.isEmpty
            else { return nil }
            return StickerDisplay(
                id: CFUUIDCreateString(nil, uuid) as String,
                frame: screen.frame, visible: screen.visibleFrame)
        }
    }
}

extension PreferredPlacement {
    // 화면 배치가 바뀌어도 같은 모니터 안에서의 위치를 유지
    static func capture(_ rect: CGRect, on displays: [StickerDisplay]) -> Self {
        let display = displays.max {
            func area(_ screen: StickerDisplay) -> CGFloat {
                let part = screen.frame.intersection(rect)
                return part.isNull ? 0 : part.width * part.height
            }
            return area($0) < area($1)
        }
        guard let display, display.frame.intersects(rect) else {
            return Self(displayID: nil, frame: rect)
        }
        return Self(
            displayID: display.id,
            frame: rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY))
    }

    func target(on displays: [StickerDisplay], fallback: CGRect) -> (frame: CGRect, areas: [CGRect]) {
        if let display = displays.first(where: { $0.id == displayID }) {
            let rect = frame.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
            return (rect, [display.visible])
        }
        // 원래 모니터가 없으면 현재 위치를 임시로 사용
        return (displayID == nil ? frame : fallback, displays.map(\.visible))
    }
}
