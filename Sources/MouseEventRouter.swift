import Cocoa

final class MouseEventRouter {
    private var panels: [NSPanel] = []
    deinit { update([]) }
    private var rightTap: CFMachPort?
    private var rightMonitor: Any?
    private var localMonitor: Any?
    private var swallowedDown = false

    // WindowServer lists windows front to back in top-left screen coordinates.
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

    private func openLockedMenu(at point: CGPoint) -> Bool {
        guard let sticker = lockedSticker(at: point) else { return false }
        DispatchQueue.main.async { [weak sticker] in
            guard let sticker, sticker.locked, sticker.window?.isVisible == true else { return }
            sticker.optionsMenu()?.popUp(positioning: nil, at: point, in: nil)
        }
        return true
    }

    func update(_ windows: [NSPanel]) {
        panels = windows
        let active = panels.contains { $0.ignoresMouseEvents == true }
        if !active {
            if let tap = rightTap {
                CFMachPortInvalidate(tap)
                rightTap = nil
            }
            if let monitor = rightMonitor {
                NSEvent.removeMonitor(monitor)
                rightMonitor = nil
            }
            if let monitor = localMonitor {
                NSEvent.removeMonitor(monitor)
                localMonitor = nil
            }
            swallowedDown = false
            return
        }
        guard rightTap == nil, rightMonitor == nil else { return }
        let mask: CGEventMask =
            (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)
        if AXIsProcessTrusted(),
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: { _, type, event, context in
                    let owner = Unmanaged<MouseEventRouter>.fromOpaque(context!).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        if let tap = owner.rightTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    } else if type == .rightMouseDown {
                        owner.swallowedDown = owner.openLockedMenu(at: event.unflippedLocation)
                        if owner.swallowedDown { return nil }
                    } else if type == .rightMouseUp && owner.swallowedDown {
                        owner.swallowedDown = false
                        return nil
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        {
            rightTap = tap
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            return
        }
        // Without Accessibility access, global mouse events are observation-only.
        rightMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDown) { [weak self] _ in
            _ = self?.openLockedMenu(at: NSEvent.mouseLocation)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            self?.openLockedMenu(at: NSEvent.mouseLocation) == true ? nil : event
        }
    }
}
