import AppKit
import FyngarinCore

/// Live camera view (what the tracker sees, after enhancement) with landmarks and stats.
final class DebugWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let view = DebugView()
    var onClose: (() -> Void)?
    var mirror = true

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 520), styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        super.init()
        window.title = "Fyngarin — Debug"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    var isVisible: Bool { window.isVisible }

    func update(_ s: FrameSnapshot, cameraName: String, trackerName: String) {
        view.snapshot = s
        view.mirror = mirror
        view.cameraName = cameraName
        view.trackerName = trackerName
        view.needsDisplay = true
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}

private final class DebugView: NSView {
    var snapshot = FrameSnapshot()
    var mirror = true
    var cameraName = ""
    var trackerName = ""

    override var isFlipped: Bool { true }

    private static let bones: [(HandJoint, HandJoint)] = [
        (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
        (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
        (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
        (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
        (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip),
        (.indexMCP, .middleMCP), (.middleMCP, .ringMCP), (.ringMCP, .littleMCP),
    ]

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        // Fit the camera image (aspect-preserving).
        var imageRect = bounds
        if let image = snapshot.image {
            let aspect = CGFloat(image.width) / CGFloat(max(1, image.height))
            let w = min(bounds.width, bounds.height * aspect)
            let h = w / aspect
            imageRect = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
            NSGraphicsContext.saveGraphicsState()
            if mirror {
                let t = NSAffineTransform()
                t.translateX(by: imageRect.midX * 2, yBy: 0)
                t.scaleX(by: -1, yBy: 1)
                t.concat()
            }
            NSImage(cgImage: image, size: imageRect.size).draw(
                in: imageRect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }

        // Landmarks are already mirrored (selfie space) — they line up with the mirrored image.
        func pt(_ p: Point2) -> NSPoint { NSPoint(x: imageRect.minX + p.x * imageRect.width, y: imageRect.minY + p.y * imageRect.height) }
        for hand in snapshot.hands {
            let bones = NSBezierPath()
            for (a, b) in Self.bones {
                bones.move(to: pt(hand.point(a)))
                bones.line(to: pt(hand.point(b)))
            }
            bones.lineWidth = 2
            NSColor.systemTeal.setStroke()
            bones.stroke()
            for joint in HandJoint.allCases {
                let c = pt(hand.point(joint))
                let conf = hand.confidence(joint)
                NSColor(calibratedHue: 0.33 * conf, saturation: 0.9, brightness: 1, alpha: 1).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)).fill()
            }
        }

        let s = snapshot
        var lines = [
            "Camera: \(cameraName)    Tracker: \(trackerName)",
            String(
                format: "FPS %.0f   tracker %.1f ms   pipeline %.1f ms   capture→app %.0f ms", s.fps, s.trackerMs, s.pipelineMs,
                s.captureLatencyMs),
            String(
                format: "Lighting: %@ (luma %.0f)%@%@", s.lighting.label, s.meanLuma, s.enhanced ? "   • enhanced" : "",
                s.edgeLightOn ? "   • edge light" : ""),
            String(
                format: "State: %@   pinch %.0f%%   hands %d%@", s.state.label, s.pinchStrength * 100, s.hands.count,
                s.paused ? "   • PAUSED" : ""),
        ]
        if s.lighting == .dark || s.lighting == .dim {
            lines.append("Tip: low light — an iPhone camera (Continuity Camera) tracks much better in the dark.")
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.55),
        ]
        (lines.joined(separator: "\n") as NSString).draw(at: NSPoint(x: 10, y: 10), withAttributes: attrs)
    }
}
