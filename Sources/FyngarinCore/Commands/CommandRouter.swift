import Foundation

/// Turns gesture events (camera space) into commands (display-normalized space) using the active bindings.
public struct CommandRouter: Sendable {
    public var bindings: BindingSet

    public init(bindings: BindingSet) {
        self.bindings = bindings
    }

    /// `map` converts a mirrored camera-space point to a normalized display point.
    public func commands(for event: GestureEvent, map: (Point2) -> Point2) -> [Command] {
        switch event {
        case .hover(let p):
            return [.pointerMove(map(p))]
        case .touchDown(let p):
            return [.pointerDown(map(p))]
        case .touchMove(let p):
            return [.pointerDrag(map(p))]
        case .touchUp(let p):
            return [.pointerUp(map(p))]
        case .click(let p):
            return bound(.pinchTap, at: map(p))
        case .rightClick(let p):
            return bound(.pinchHold, at: map(p))
        case .gesture(let trigger, let p):
            return bound(trigger, at: map(p))
        case .scroll(let dx, let dy, let phase):
            return [.scroll(dx: dx, dy: dy, phase: phase, momentum: nil)]
        case .scrollMomentum(let dx, let dy, let phase):
            return [.scroll(dx: dx, dy: dy, phase: nil, momentum: phase)]
        case .zoom(let steps):
            let action: SystemAction = steps > 0 ? .zoomIn : .zoomOut
            return Array(repeating: .system(action), count: abs(steps))
        case .clutch(let paused):
            return [.pauseChanged(paused)]
        }
    }

    private func bound(_ trigger: GestureTrigger, at point: Point2) -> [Command] {
        switch bindings.command(for: trigger) {
        case .none:
            return []
        case .click(let button, let count):
            // Pointer gestures act where the hand pointed, not wherever the pointer drifted to.
            return [.pointerClick(point, button: button, count: count)]
        case let other:
            return [other]
        }
    }
}
