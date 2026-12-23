import Cocoa

final class MouseEventRouter {
    private var panels: [NSPanel] = []
    deinit { update([]) }
    private var rightTap: CFMachPort?
    private var permissionTimer: Timer?
    private var click = LockedClick()
    var onRoutingChange: (() -> Void)?
    var needsPermission: Bool { !panels.isEmpty && rightTap == nil }

    // WindowServer는 화면 왼쪽 위를 원점으로 삼고, 앞에 있는 창부터 순서대로 반환
    private func lockedSticker(at point: CGPoint) -> Sticker? {
        let candidates = panels.compactMap { panel -> NSPanel? in
            guard panel.isVisible, panel.isOnActiveSpace,
                panel.ignoresMouseEvents, panel.frame.contains(point)
            else { return nil }
            return panel
        }
        guard !candidates.isEmpty, let top = NSScreen.screens.first?.frame.maxY,
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let location = CGPoint(x: point.x, y: top - point.y)
        for info in windows {
            guard let id = info[kCGWindowNumber as String] as? Int,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds),
                rect.contains(location)
            else { continue }
            if let panel = candidates.first(where: { $0.windowNumber == id }) {
                return panel.contentView as? Sticker
            }
            if (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                (info[kCGWindowLayer as String] as? Int ?? 0) < Int(CGWindowLevelForKey(.cursorWindow))
            {
                return nil
            }
        }
        return nil
    }

    // 다른 앱에 전달된 이벤트는 취소할 수 없으므로 이벤트 탭에서만 메뉴를 염
    func update(_ windows: [NSPanel]) {
        panels = windows.filter { $0.ignoresMouseEvents }
        if panels.isEmpty {
            permissionTimer?.invalidate()
            permissionTimer = nil
            disconnect()
            return
        }
        if permissionTimer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                guard let self else { return }
                let previous = self.needsPermission
                self.syncAccess()
                if previous != self.needsPermission { self.onRoutingChange?() }
            }
            timer.tolerance = 1
            permissionTimer = timer
        }
        syncAccess()
    }

    private func disconnect() {
        if let tap = rightTap { CFMachPortInvalidate(tap) }
        rightTap = nil
        click = LockedClick()
    }

    private func syncAccess() {
        guard AXIsProcessTrusted() else {
            disconnect()
            return
        }
        if let tap = rightTap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) { return }
        disconnect()
        let mask: CGEventMask =
            (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                let owner = Unmanaged<MouseEventRouter>.fromOpaque(context!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    owner.click = LockedClick()
                    if let tap = owner.rightTap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else if owner.consume(type, at: event.unflippedLocation) {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        else { return }
        rightTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func consume(_ type: CGEventType, at point: CGPoint) -> Bool {
        if type == .rightMouseDown {
            let target = lockedSticker(at: point)
            return click.begin(target)
        }
        guard type == .rightMouseUp else { return false }
        return click.end { sticker in
            DispatchQueue.main.async { [weak sticker] in
                guard let sticker, sticker.locked, let window = sticker.window,
                      window.isVisible, window.frame.contains(point) else { return }
                sticker.optionsMenu()?.popUp(positioning: nil, at: point, in: nil)
            }
        }
    }
}

// 누름과 뗌을 모두 차단한 후에만 메뉴를 한 번 표시
struct LockedClick {
    private weak var target: Sticker?
    private var captured = false

    mutating func begin(_ sticker: Sticker?) -> Bool {
        target = sticker
        captured = sticker?.locked == true
        return captured
    }

    mutating func end(show: (Sticker) -> Void) -> Bool {
        guard captured else { return false }
        captured = false
        if let target, target.locked { show(target) }
        target = nil
        return true
    }
}
