import Cocoa

final class BoundingBoxView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var corners: [CGPoint] {
        [
            CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0),
            CGPoint(x: 0, y: bounds.height), CGPoint(x: bounds.width, y: bounds.height),
        ]
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setStroke()
        NSColor.white.setFill()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
        for p in corners {
            let x = p.x == 0 ? 1 : p.x - 11
            let y = p.y == 0 ? 1 : p.y - 11
            let handle = NSBezierPath(
                roundedRect: CGRect(x: x, y: y, width: 10, height: 10), xRadius: 2, yRadius: 2)
            handle.lineWidth = 2
            handle.fill()
            handle.stroke()
        }
    }
}
