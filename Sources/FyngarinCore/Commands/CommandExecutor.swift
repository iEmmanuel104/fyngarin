import CoreGraphics
import Foundation
import QuartzCore

/// App-provided actions that need AppKit (media keys, launching apps, speech, Fyngarin UI).
public protocol CommandHost: AnyObject {
    /// Return true if handled (e.g. media keys); false to let the executor fall back to a shortcut.
    func perform(system action: SystemAction) -> Bool
    func openApp(_ name: String) -> Bool
    func openURL(_ url: String) -> Bool
    func runShortcut(_ name: String)
    func perform(app action: AppAction)
    func speak(_ text: String)
    func pauseChanged(_ paused: Bool)
}

/// Pointer output decoupled from the camera rate: commands set targets, the display tick
/// posts smoothed positions at the display's refresh rate (60/120 Hz).
public final class PointerOutput {
    public let injector: EventInjector
    private let lock = NSLock()
    private var smoother = CursorSmoother()
    private var lastPosted: CGPoint?
    private var lastTargetTime = 0.0
    private var _smoothingEnabled = true

    public init(injector: EventInjector) {
        self.injector = injector
    }

    public var smoothingEnabled: Bool {
        get { lock.withLock { _smoothingEnabled } }
        set { lock.withLock { _smoothingEnabled = newValue } }
    }

    /// The position the pointer is heading to (for the HUD), if active.
    public var currentPosition: CGPoint? { lock.withLock { lastPosted } }

    public func move(to point: CGPoint, at time: Double) {
        let direct = lock.withLock { () -> Bool in
            lastTargetTime = time
            if _smoothingEnabled {
                smoother.setTarget(point, at: time)
                return false
            }
            lastPosted = point
            return true
        }
        if direct { injector.move(to: point) }
    }

    /// Called on every display refresh. Posts a move only if the pointer actually moved.
    @discardableResult
    public func tick(at time: Double) -> CGPoint? {
        let next = lock.withLock { () -> CGPoint? in
            guard _smoothingEnabled, smoother.hasTarget, time - lastTargetTime < 0.5 else { return nil }
            guard let p = smoother.position(at: time) else { return nil }
            if let last = lastPosted, hypot(p.x - last.x, p.y - last.y) < 0.25 { return nil }
            lastPosted = p
            return p
        }
        if let next { injector.move(to: next) }
        return next
    }

    public func press(at point: CGPoint, at time: Double) {
        lock.withLock {
            smoother.snap(to: point, at: time)
            lastPosted = point
            lastTargetTime = time
        }
        injector.move(to: point)
        injector.leftDown(at: point)
    }

    public func release(at point: CGPoint, at time: Double) {
        let where_ = lock.withLock { () -> CGPoint in
            smoother.snap(to: point, at: time)
            lastPosted = point
            return point
        }
        injector.leftUp(at: where_)
    }

    public func click(at point: CGPoint, button: MouseButton, count: Int, at time: Double) {
        lock.withLock {
            smoother.snap(to: point, at: time)
            lastPosted = point
            lastTargetTime = time
        }
        injector.click(at: point, button: button, count: count)
    }

    public func reset() {
        lock.withLock {
            smoother.reset()
            lastPosted = nil
        }
    }
}

/// Executes commands from any source (gestures, voice, assistant, URL scheme, Shortcuts).
public final class CommandExecutor {
    public let injector: EventInjector
    public let pointer: PointerOutput
    public weak var host: CommandHost?

    private let lock = NSLock()
    private var _display: DisplayProfile?
    private var clickTimes: [Double] = []
    /// Safety limit on synthetic clicks.
    public var maxClicksPerSecond = 8

    public init(injector: EventInjector = EventInjector()) {
        self.injector = injector
        pointer = PointerOutput(injector: injector)
    }

    /// Display the pointer commands target.
    public var display: DisplayProfile? {
        get { lock.withLock { _display } }
        set { lock.withLock { _display = newValue } }
    }

    private func global(_ p: Point2) -> CGPoint {
        if let display { return display.globalPoint(p) }
        return EventInjector.screenPoint(p)
    }

    private func allowClick(at time: Double) -> Bool {
        lock.withLock {
            clickTimes.removeAll { time - $0 > 1 }
            guard clickTimes.count < maxClicksPerSecond else { return false }
            clickTimes.append(time)
            return true
        }
    }

    /// Executes a command. Returns false when it was refused or could not run.
    @discardableResult
    public func execute(_ command: Command, at time: Double = CACurrentMediaTime()) -> Bool {
        switch command {
        case .none:
            return true
        case .pointerMove(let p):
            pointer.move(to: global(p), at: time)
        case .pointerDown(let p):
            pointer.press(at: global(p), at: time)
        case .pointerDrag(let p):
            pointer.move(to: global(p), at: time)
        case .pointerUp(let p):
            pointer.release(at: global(p), at: time)
        case .pointerClick(let p, let button, let count):
            guard allowClick(at: time) else { return false }
            pointer.click(at: global(p), button: button, count: count, at: time)
        case .click(let button, let count):
            guard allowClick(at: time) else { return false }
            pointer.click(at: EventInjector.currentPointer, button: button, count: count, at: time)
        case .scroll(let dx, let dy, let phase, let momentum):
            injector.scroll(dx: dx, dy: dy, phase: phase, momentum: momentum)
        case .keyShortcut(let combo):
            injector.press(combo)
        case .typeText(let text):
            return injector.type(text)
        case .system(let action):
            if host?.perform(system: action) == true { return true }
            guard let combo = action.keyCombo else { return false }
            injector.press(combo)
        case .openApp(let name):
            return host?.openApp(name) ?? false
        case .openURL(let url):
            return host?.openURL(url) ?? false
        case .runShortcut(let name):
            host?.runShortcut(name)
        case .app(let action):
            host?.perform(app: action)
        case .speak(let text):
            host?.speak(text)
        case .pauseChanged(let paused):
            injector.releaseAll()
            pointer.reset()
            host?.pauseChanged(paused)
        }
        return true
    }
}
