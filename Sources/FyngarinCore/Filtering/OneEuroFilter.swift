import Foundation

/// One Euro filter (Casiez, Roussel & Vogel, CHI 2012): adaptive low-pass filter.
/// At low speed it smooths heavily (kills jitter while hovering); at high speed the
/// cutoff rises so the cursor keeps up with fast motion.
public struct OneEuroFilter: Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var derivativeCutoff: Double

    private var previousValue: Double?
    private var previousDerivative: Double = 0
    private var previousTime: Double?

    public init(minCutoff: Double = 1.0, beta: Double = 6.0, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    public mutating func filter(_ value: Double, timestamp t: Double) -> Double {
        guard let xPrev = previousValue, let tPrev = previousTime, t > tPrev else {
            previousValue = value
            previousTime = t
            previousDerivative = 0
            return value
        }
        let dt = t - tPrev
        let dx = (value - xPrev) / dt
        let aD = Self.alpha(cutoff: derivativeCutoff, dt: dt)
        let dxHat = aD * dx + (1 - aD) * previousDerivative
        let cutoff = minCutoff + beta * abs(dxHat)
        let a = Self.alpha(cutoff: cutoff, dt: dt)
        let xHat = a * value + (1 - a) * xPrev
        previousValue = xHat
        previousDerivative = dxHat
        previousTime = t
        return xHat
    }

    public mutating func reset() {
        previousValue = nil
        previousTime = nil
        previousDerivative = 0
    }
}

public struct OneEuroFilter2D: Sendable {
    private var fx: OneEuroFilter
    private var fy: OneEuroFilter

    public init(minCutoff: Double = 1.0, beta: Double = 6.0, derivativeCutoff: Double = 1.0) {
        fx = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
        fy = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
    }

    public mutating func filter(_ p: Point2, timestamp t: Double) -> Point2 {
        Point2(fx.filter(p.x, timestamp: t), fy.filter(p.y, timestamp: t))
    }

    public mutating func reset() {
        fx.reset()
        fy.reset()
    }

    public mutating func setParameters(minCutoff: Double, beta: Double) {
        fx.minCutoff = minCutoff; fx.beta = beta
        fy.minCutoff = minCutoff; fy.beta = beta
    }
}
