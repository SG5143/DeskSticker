import Cocoa

@MainActor
final class MouseEventRouter {
    private var panels: [NSPanel] = []
    private var passThroughIDs = Set<Int>()
    isolated deinit { update([]) }
    private var rightTap: CFMachPort?
    private var permissionTimer: Timer?
    private var click = LockedClick()
    var onRoutingChange: (() -> Void)?
    var needsPermission: Bool { !panels.isEmpty && rightTap == nil }

    // 화면 왼쪽 위를 기준으로 맨 앞 창부터 확인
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
            guard let id = info[kCGWindowNumber as String] as? Int, !passThroughIDs.contains(id),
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

    // 아래 창으로 우클릭이 전달되지 않을 때만 메뉴 표시
    func update(_ entries: [StickerEntry]) {
        panels.removeAll(keepingCapacity: true)
        passThroughIDs.removeAll(keepingCapacity: true)
        for entry in entries {
            guard let panel = entry.panel else { continue }
            if entry.passesThrough {
                passThroughIDs.insert(panel.windowNumber)
            } else if entry.routesLockedClick {
                panels.append(panel)
            }
        }
        if panels.isEmpty {
            permissionTimer?.invalidate()
            permissionTimer = nil
            disconnect()
            return
        }
        if permissionTimer == nil {
            let timer = Timer.onMain(every: 3, repeats: true, mode: .default) { [weak self] in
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
                // 이벤트는 아래에서 등록한 메인 실행 루프에서만 들어온다.
                let owner = Unmanaged<MouseEventRouter>.fromOpaque(context!).takeUnretainedValue()
                let point = event.unflippedLocation
                let consumed = MainActor.assumeIsolated {
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        owner.click = LockedClick()
                        if let tap = owner.rightTap { CGEvent.tapEnable(tap: tap, enable: true) }
                        return false
                    }
                    return owner.consume(type, at: point)
                }
                if consumed { return nil }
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
                guard let sticker, sticker.routesLockedClick, let window = sticker.window,
                      window.isVisible, window.frame.contains(point) else { return }
                sticker.optionsMenu()?.popUp(positioning: nil, at: point, in: nil)
            }
        }
    }
}

// 우클릭 버튼을 눌렀다 떼면 메뉴를 한 번만 표시
@MainActor
struct LockedClick {
    private weak var target: Sticker?
    private var captured = false

    mutating func begin(_ sticker: Sticker?) -> Bool {
        target = sticker
        captured = sticker?.routesLockedClick == true
        return captured
    }

    mutating func end(show: (Sticker) -> Void) -> Bool {
        guard captured else { return false }
        captured = false
        if let target, target.routesLockedClick { show(target) }
        target = nil
        return true
    }
}
