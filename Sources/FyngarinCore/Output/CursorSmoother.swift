import CoreGraphics
import Foundation

/// Turns camera-rate cursor targets (30–60 Hz) into display-rate positions (60–120 Hz).
///
/// Between camera frames it predicts a short way ahead along the measured velocity (hides
/// camera latency) and eases toward that prediction, so the pointer glides instead of
/// stepping once per camera frame.
public struct CursorSmoother: Sendable {
    /// Longest look-ahead past the newest target (seconds).
    public var predictionHorizon = 0.025
    /// Easing time constant (seconds); smaller = snappier.
    public var timeConstant = 0.012
    /// Jumps larger than this (points) snap immediately (new hand, display change).
    public var snapDistance: Double = 400

    private var target: CGPoint?
    private var targetTime = 0.0
    private var velocity = CGVector.zero
    private var position: CGPoint?
    private var lastTick: Double?

    public init() {}

    public var hasTarget: Bool { target != nil }

    public mutating func setTarget(_ point: CGPoint, at time: Double) {
        if let previous = target, time > targetTime {
            let dt = time - targetTime
            // Raw velocity between the last two targets: the input is already One Euro-filtered, and an
            // averaged velocity would keep predicting past a hand that has stopped.
            velocity = CGVector(dx: (point.x - previous.x) / dt, dy: (point.y - previous.y) / dt)
        } else {
            velocity = .zero
        }
        if let current = position, hypot(point.x - current.x, point.y - current.y) > snapDistance {
            position = point
            velocity = .zero
        }
        target = point
        targetTime = time
    }

    /// Position to show at display-tick `time`, or nil when there is no target.
    public mutating func position(at time: Double) -> CGPoint? {
        guard let target else { return nil }
        let ahead = min(max(0, time - targetTime), predictionHorizon)
        let predicted = CGPoint(x: target.x + velocity.dx * ahead, y: target.y + velocity.dy * ahead)
        guard let current = position, let last = lastTick, time > last else {
            position = predicted
            lastTick = time
            return predicted
        }
        let k = 1 - exp(-(time - last) / timeConstant)
        let next = CGPoint(x: current.x + (predicted.x - current.x) * k, y: current.y + (predicted.y - current.y) * k)
        position = next
        lastTick = time
        return next
    }

    /// Jump straight to a point (used for clicks so they land exactly where aimed).
    public mutating func snap(to point: CGPoint, at time: Double) {
        target = point
        targetTime = time
        position = point
        velocity = .zero
        lastTick = time
    }

    public mutating func reset() {
        target = nil
        position = nil
        velocity = .zero
        lastTick = nil
    }
}
