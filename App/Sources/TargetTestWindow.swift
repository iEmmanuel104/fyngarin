import AppKit
import QuartzCore

/// 9-target tap test: measures hit rate, time-to-tap and error distance.
final class TargetTestController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let view = TargetTestView()
    var onClose: (() -> Void)?

    override init() {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Fyngarin — Target Test (tap each highlighted target)"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrame(frame, display: true)
    }

    func show() {
        view.restart()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}

private final class TargetTestView: NSView {
    private var order: [Int] = []
    private var step = 0
    private var hits = 0
    private var times: [Double] = []
    private var errors: [Double] = []
    private var stepStart = CACurrentMediaTime()
    private let radius: CGFloat = 44

    func restart() {
        order = Array(0..<9).shuffled()
        step = 0
        hits = 0
        times = []
        errors = []
        stepStart = CACurrentMediaTime()
        needsDisplay = true
    }

    private func center(_ i: Int) -> NSPoint {
        let col = CGFloat(i % 3), row = CGFloat(i / 3)
        return NSPoint(x: bounds.width * (0.15 + 0.35 * col), y: bounds.height * (0.15 + 0.35 * row))
    }

    override func mouseDown(with event: NSEvent) {
        guard step < order.count else { restart(); return }
        let p = convert(event.locationInWindow, from: nil)
        let c = center(order[step])
        let d = hypot(p.x - c.x, p.y - c.y)
        if d <= radius { hits += 1 }
        errors.append(Double(d))
        times.append(CACurrentMediaTime() - stepStart)
        step += 1
        stepStart = CACurrentMediaTime()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        if step >= order.count {
            let meanTime = times.reduce(0, +) / Double(max(1, times.count))
            let meanErr = errors.reduce(0, +) / Double(max(1, errors.count))
            let text = String(
                format: "Hit rate: %d/9 (%.0f%%)   Mean time-to-tap: %.2f s   Mean error: %.0f pt\nClick anywhere to run again.", hits,
                Double(hits) / 9 * 100, meanTime, meanErr)
            (text as NSString).draw(at: NSPoint(x: 30, y: bounds.height / 2), withAttributes: attrs)
            return
        }
        for i in 0..<9 {
            let c = center(i)
            let active = i == order[step]
            let r = active ? radius : 10
            let circle = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            (active ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setFill()
            circle.fill()
        }
        ("Target \(step + 1)/9 — hits so far: \(hits)" as NSString).draw(at: NSPoint(x: 20, y: bounds.height - 40), withAttributes: attrs)
    }
}
