import AppKit
import FyngarinCore

/// A small click-through panel that follows the pointer and draws the touch ring (and a
/// short hint while you're learning). It never covers the screen: ~120 pt square.
final class HUDPanel {
    private let panel: NSPanel
    private let view = HUDView()
    private static let size = NSSize(width: 220, height: 120)
    private var visible = false

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.sharingType = .none  // keep the ring out of screenshots and screen recordings
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = view
    }

    /// Positions the ring centre at a global (top-left origin) point.
    func show(at global: CGPoint, pinch: Double, state: InteractionState, hint: String?) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoa = NSPoint(x: global.x, y: primaryHeight - global.y)
        panel.setFrameOrigin(NSPoint(x: cocoa.x - Self.size.width / 2, y: cocoa.y - 60))
        if view.pinch != pinch || view.state != state || view.hint != hint {
            view.pinch = pinch
            view.state = state
            view.hint = hint
            view.needsDisplay = true
        }
        if !visible {
            panel.orderFrontRegardless()
            visible = true
        }
    }

    func hide() {
        guard visible else { return }
        panel.orderOut(nil)
        visible = false
    }
}

private final class HUDView: NSView {
    var pinch = 0.0
    var state: InteractionState = .idle
    var hint: String?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        bounds.fill()
        let center = NSPoint(x: bounds.midX, y: 60)
        let radius = 26 - 13 * pinch
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ring.lineWidth = 3
        let accent = NSColor.controlAccentColor

        switch state {
        case .paused, .suppressed:
            ring.setLineDash([4, 4], count: 2, phase: 0)
            NSColor.systemGray.withAlphaComponent(0.85).setStroke()
            ring.stroke()
            return
        case .dragging:
            accent.withAlphaComponent(0.55).setFill()
            ring.fill()
        case .pinchPending, .longPressed:
            accent.withAlphaComponent(0.3).setFill()
            ring.fill()
        case .scrolling, .zooming:
            NSColor.systemGreen.withAlphaComponent(0.35).setFill()
            ring.fill()
        default:
            break
        }
        // A dark halo under a light stroke stays visible on light and dark content.
        let halo = ring.copy() as! NSBezierPath
        halo.lineWidth = 6
        NSColor.black.withAlphaComponent(0.35).setStroke()
        halo.stroke()
        ((state == .scrolling || state == .zooming) ? NSColor.systemGreen : NSColor.white).setStroke()
        ring.stroke()

        if let hint {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let text = hint as NSString
            let size = text.size(withAttributes: attrs)
            let box = NSRect(x: bounds.midX - size.width / 2 - 8, y: 6, width: size.width + 16, height: size.height + 6)
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
            text.draw(at: NSPoint(x: box.minX + 8, y: box.minY + 3), withAttributes: attrs)
        }
    }
}

/// Opt-in "edge light": four thin strips at the display edges that light your hand in a dark room.
/// Only shown when the user turns it on (or picks "Auto in dark rooms").
final class EdgeLight {
    private var windows: [NSWindow] = []
    private(set) var isShown = false

    func show(on screen: NSScreen) {
        hide()
        let f = screen.frame
        let t = (min(f.width, f.height) * 0.025).rounded()
        let rects = [
            NSRect(x: f.minX, y: f.maxY - t, width: f.width, height: t),
            NSRect(x: f.minX, y: f.minY, width: f.width, height: t),
            NSRect(x: f.minX, y: f.minY + t, width: t, height: f.height - 2 * t),
            NSRect(x: f.maxX - t, y: f.minY + t, width: t, height: f.height - 2 * t),
        ]
        windows = rects.map { rect in
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = NSColor(calibratedRed: 1, green: 0.97, blue: 0.92, alpha: 0.9)
            w.ignoresMouseEvents = true
            w.level = .statusBar
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.sharingType = .none
            w.isReleasedWhenClosed = false
            w.orderFrontRegardless()
            return w
        }
        isShown = true
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        isShown = false
    }
}
