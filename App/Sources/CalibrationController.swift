import AppKit
import FyngarinCore

/// 4-point calibration: the user pinches at each target; we fit a homography from
/// the measured camera-space pinch points to the target screen positions.
final class CalibrationController: NSObject {
    private let window: KeyableWindow
    private let view = CalibrationView()
    private var captured: [Point2] = []
    private let onFinish: (Homography?) -> Void

    init(screen: NSScreen?, onFinish: @escaping (Homography?) -> Void) {
        self.onFinish = onFinish
        let frame = (screen ?? NSScreen.main)?.frame ?? .zero
        window = KeyableWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        window.backgroundColor = NSColor.black.withAlphaComponent(0.82)
        window.isOpaque = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.onEscape = { [weak self] in self?.finish(nil) }
        view.index = 0
    }

    func start() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Called with the camera-space point of each pinch (tap) during calibration.
    func capture(_ point: Point2) {
        captured.append(point)
        if captured.count == ScreenMapper.calibrationTargets.count {
            finish(Homography.solve(from: captured, to: ScreenMapper.calibrationTargets))
        } else {
            view.index = captured.count
            view.needsDisplay = true
        }
    }

    private func finish(_ result: Homography?) {
        window.orderOut(nil)
        onFinish(result)
    }
}

final class KeyableWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
}

private final class CalibrationView: NSView {
    var index = 0

    override func draw(_ dirtyRect: NSRect) {
        let targets = ScreenMapper.calibrationTargets
        for (i, t) in targets.enumerated() {
            let c = NSPoint(x: t.x * bounds.width, y: (1 - t.y) * bounds.height)
            let r: CGFloat = i == index ? 34 : 12
            let circle = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            if i < index {
                NSColor.systemGreen.setFill(); circle.fill()
            } else if i == index {
                NSColor.controlAccentColor.withAlphaComponent(0.35).setFill(); circle.fill()
                circle.lineWidth = 4
                NSColor.white.setStroke(); circle.stroke()
                let cross = NSBezierPath()
                cross.move(to: NSPoint(x: c.x - 10, y: c.y)); cross.line(to: NSPoint(x: c.x + 10, y: c.y))
                cross.move(to: NSPoint(x: c.x, y: c.y - 10)); cross.line(to: NSPoint(x: c.x, y: c.y + 10))
                cross.lineWidth = 2
                cross.stroke()
            } else {
                NSColor.white.withAlphaComponent(0.3).setFill(); circle.fill()
            }
        }
        let text =
            "Calibration \(min(index + 1, 4))/4 — point at the highlighted target and pinch (thumb + index), then release.\nKeep your hand where it feels comfortable to reach.   Esc to cancel."
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 20, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style,
        ]
        let rect = NSRect(x: bounds.width * 0.15, y: bounds.height * 0.45, width: bounds.width * 0.7, height: 80)
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }
}
