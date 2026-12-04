import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import QuartzCore

/// Posts synthetic mouse, scroll and keyboard events through Quartz Event Services.
/// Requires the Accessibility permission. Every event is tagged with
/// `EventInjector.signature` so input monitors can tell ours from real devices.
/// Thread-safe: called from the capture queue and the display tick.
public final class EventInjector {
    public static let signature: Int64 = 0x4659_4E47  // "FYNG"

    private let lock = NSRecursiveLock()
    private var _enabled = true
    private var _invertScroll = false
    private var _lastPostTime: Double = 0

    public var enabled: Bool {
        get { locked { _enabled } }
        set { locked { _enabled = newValue } }
    }
    /// Flip scroll direction (default follows the fingers like a touchscreen).
    public var invertScroll: Bool {
        get { locked { _invertScroll } }
        set { locked { _invertScroll = newValue } }
    }
    public var lastPostTime: Double { locked { _lastPostTime } }
    public var isLeftDown: Bool { locked { leftIsDown } }

    private let source = CGEventSource(stateID: .hidSystemState)
    private var leftIsDown = false
    private var clickCount = 0
    private var lastClickTime: Double = 0
    private var lastClickPoint = CGPoint.zero
    private var scrollRemainder = CGPoint.zero

    public init() {}

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// True while a password field (or similar) has Secure Event Input on; we never type then.
    public static var isSecureInputActive: Bool { IsSecureEventInputEnabled() }

    /// Main display bounds in global (top-left origin) coordinates.
    public static var displayBounds: CGRect { CGDisplayBounds(CGMainDisplayID()) }

    /// Converts a normalized screen point to a global display point.
    public static func screenPoint(_ p: Point2, in bounds: CGRect = displayBounds) -> CGPoint {
        CGPoint(
            x: min(bounds.maxX - 1, bounds.minX + p.x * bounds.width),
            y: min(bounds.maxY - 1, bounds.minY + p.y * bounds.height)
        )
    }

    /// Current real pointer location (global, top-left origin).
    public static var currentPointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: Pointer

    public func move(to point: CGPoint) {
        locked {
            let type: CGEventType = leftIsDown ? .leftMouseDragged : .mouseMoved
            post(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
        }
    }

    public func leftDown(at point: CGPoint, clickState: Int? = nil) {
        locked {
            let now = CACurrentMediaTime()
            if let clickState {
                clickCount = clickState
            } else {
                let isRepeat = now - lastClickTime < 0.45 && hypot(point.x - lastClickPoint.x, point.y - lastClickPoint.y) < 24
                clickCount = isRepeat ? min(clickCount + 1, 3) : 1
            }
            lastClickTime = now
            lastClickPoint = point
            leftIsDown = true
            let e = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
            e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
            post(e)
        }
    }

    public func leftDrag(to point: CGPoint) {
        locked {
            post(CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left))
        }
    }

    public func leftUp(at point: CGPoint) {
        locked {
            leftIsDown = false
            let e = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
            e?.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, clickCount)))
            post(e)
        }
    }

    /// Clicks `count` times (2 = double-click) with the given button.
    public func click(at point: CGPoint, button: MouseButton = .left, count: Int = 1) {
        locked {
            move(to: point)
            switch button {
            case .left:
                if count <= 1 {
                    leftDown(at: point)
                    leftUp(at: point)
                } else {
                    for n in 1...min(count, 3) {
                        leftDown(at: point, clickState: n)
                        leftUp(at: point)
                    }
                }
            case .right:
                post(CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right))
                post(CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right))
            }
        }
    }

    /// Releases a held button (used by the kill switch, watchdog and when tracking stops).
    public func releaseAll() {
        locked {
            guard leftIsDown else { return }
            let wasEnabled = _enabled
            _enabled = true
            leftUp(at: Self.currentPointer)
            _enabled = wasEnabled
        }
    }

    // MARK: Scroll

    /// `dx`/`dy` in pixels with touch semantics (positive dy = fingers moved down = content moves down).
    public func scroll(dx: Double, dy: Double, phase: ScrollPhase?, momentum: MomentumPhase?) {
        locked {
            let sign = _invertScroll ? -1.0 : 1.0
            let totalX = dx * sign + scrollRemainder.x
            let totalY = dy * sign + scrollRemainder.y
            let ix = Int32(totalX.rounded(.towardZero))
            let iy = Int32(totalY.rounded(.towardZero))
            scrollRemainder = CGPoint(x: totalX - Double(ix), y: totalY - Double(iy))
            let isPhaseBoundary = (phase != nil && phase != .changed) || (momentum != nil && momentum != .changed)
            if ix == 0 && iy == 0 && !isPhaseBoundary { return }

            guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: iy, wheel2: ix, wheel3: 0)
            else { return }
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            if let phase {
                let value: Int64
                switch phase {
                case .began: value = 1
                case .changed: value = 2
                case .ended: value = 4
                }
                e.setIntegerValueField(.scrollWheelEventScrollPhase, value: value)
            }
            if let momentum {
                let value: Int64
                switch momentum {
                case .began: value = 1
                case .changed: value = 2
                case .ended: value = 3
                }
                e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: value)
            }
            post(e)
        }
    }

    // MARK: Keyboard

    /// Presses and releases a shortcut.
    public func press(_ combo: KeyCombo) {
        locked {
            var flags = CGEventFlags()
            if combo.command { flags.insert(.maskCommand) }
            if combo.option { flags.insert(.maskAlternate) }
            if combo.control { flags.insert(.maskControl) }
            if combo.shift { flags.insert(.maskShift) }
            // Arrow and function keys carry these flags on real keyboards; some apps check them.
            if (0x7B...0x7E).contains(combo.keyCode) { flags.insert([.maskSecondaryFn, .maskNumericPad]) }
            if combo.keyCode == 0x67 { flags.insert(.maskSecondaryFn) }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: down)
                e?.flags = flags
                post(e)
            }
        }
    }

    /// Types text into the focused field. Refuses (returns false) while Secure Event Input is on.
    @discardableResult
    public func type(_ text: String) -> Bool {
        guard !Self.isSecureInputActive else { return false }
        locked {
            let units = Array(text.utf16)
            var index = 0
            while index < units.count {
                let chunk = Array(units[index..<min(index + 16, units.count)])
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    chunk.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                    post(e)
                }
                index += 16
            }
        }
        return true
    }

    private func post(_ event: CGEvent?) {
        guard _enabled, let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: Self.signature)
        event.post(tap: .cghidEventTap)
        _lastPostTime = CACurrentMediaTime()
    }
}
