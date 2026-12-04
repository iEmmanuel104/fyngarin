import Foundation

public enum LightingState: String, Codable, CaseIterable, Sendable {
    case bright, normal, dim, dark, backlit

    public var isLowLight: Bool { self == .dim || self == .dark }

    public var label: String {
        switch self {
        case .bright: return "Bright"
        case .normal: return "Normal"
        case .dim: return "Dim"
        case .dark: return "Dark"
        case .backlit: return "Backlit"
        }
    }
}

/// Luma statistics on a 0–255 scale.
public struct LumaStats: Equatable, Sendable {
    public var mean: Double
    public var p05: Double
    public var p95: Double
    /// Mean of the central region (where the hand usually is).
    public var centerMean: Double
    /// Mean of the outer ring (windows / lamps behind the user show up here).
    public var borderMean: Double

    public init(mean: Double, p05: Double, p95: Double, centerMean: Double, borderMean: Double) {
        self.mean = mean
        self.p05 = p05
        self.p95 = p95
        self.centerMean = centerMean
        self.borderMean = borderMean
    }

    /// `samples` is a row-major grid of luma values, `width` × `height`.
    public static func compute(samples: [UInt8], width: Int, height: Int) -> LumaStats {
        guard !samples.isEmpty, width > 0, height > 0 else {
            return LumaStats(mean: 0, p05: 0, p95: 0, centerMean: 0, borderMean: 0)
        }
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        var centerTotal = 0, centerCount = 0
        var borderTotal = 0, borderCount = 0
        let x0 = width / 4, x1 = width - width / 4
        let y0 = height / 4, y1 = height - height / 4
        for y in 0..<height {
            for x in 0..<width {
                let v = Int(samples[y * width + x])
                histogram[v] += 1
                total += v
                if x >= x0 && x < x1 && y >= y0 && y < y1 {
                    centerTotal += v; centerCount += 1
                } else {
                    borderTotal += v; borderCount += 1
                }
            }
        }
        let n = samples.count
        func percentile(_ p: Double) -> Double {
            let target = Int(Double(n) * p)
            var cumulative = 0
            for (value, count) in histogram.enumerated() {
                cumulative += count
                if cumulative > target { return Double(value) }
            }
            return 255
        }
        return LumaStats(
            mean: Double(total) / Double(n),
            p05: percentile(0.05),
            p95: percentile(0.95),
            centerMean: centerCount > 0 ? Double(centerTotal) / Double(centerCount) : 0,
            borderMean: borderCount > 0 ? Double(borderTotal) / Double(borderCount) : 0
        )
    }
}

/// Classifies scene lighting with hysteresis (thresholds shift toward the current
/// state) plus debouncing (a new state must persist for `requiredFrames`).
public final class LightingAnalyzer {
    public private(set) var state: LightingState = .normal
    public private(set) var smoothedMean: Double = 128
    public var requiredFrames: Int

    private var candidate: LightingState = .normal
    private var candidateCount = 0
    private var hasSample = false

    public init(requiredFrames: Int = 12) {
        self.requiredFrames = requiredFrames
    }

    public func reset() {
        state = .normal
        candidate = .normal
        candidateCount = 0
        hasSample = false
    }

    @discardableResult
    public func update(_ stats: LumaStats) -> LightingState {
        smoothedMean = hasSample ? smoothedMean * 0.8 + stats.mean * 0.2 : stats.mean
        hasSample = true
        var smoothed = stats
        smoothed.mean = smoothedMean
        let proposed = Self.classify(smoothed, current: state)
        if proposed == state {
            candidateCount = 0
            candidate = state
        } else if proposed == candidate {
            candidateCount += 1
            if candidateCount >= requiredFrames {
                state = proposed
                candidateCount = 0
            }
        } else {
            candidate = proposed
            candidateCount = 1
            if requiredFrames <= 1 { state = proposed; candidateCount = 0 }
        }
        return state
    }

    /// Stateless classification; `current` widens the band of the state we are already in.
    public static func classify(_ s: LumaStats, current: LightingState) -> LightingState {
        let margin = 8.0
        func shift(_ base: Double, for st: LightingState, darker: Bool) -> Double {
            // When already in `st`, require crossing the threshold by `margin` to leave it.
            guard current == st else { return base }
            return darker ? base + margin : base - margin
        }
        // Backlit: bright surround, dark subject, strong highlights.
        let backlitContrast = current == .backlit ? 35.0 : 45.0
        if s.borderMean - s.centerMean > backlitContrast && s.p95 > 200 && s.centerMean < 120 {
            return .backlit
        }
        if s.mean < shift(35, for: .dark, darker: true) { return .dark }
        if s.mean < shift(75, for: .dim, darker: true) { return .dim }
        if s.mean > shift(175, for: .bright, darker: false) { return .bright }
        return .normal
    }
}

/// Decides when the on-screen "edge light" should be on in automatic mode.
/// The edge light brightens the scene itself, so it learns its own contribution
/// and only turns off once *ambient* light (without its help) would be normal.
public final class EdgeLightController {
    public enum Mode: String, Codable, CaseIterable, Sendable { case auto, on, off }

    public var mode: Mode
    public private(set) var isOn = false

    private var baseline: Double = 0
    private var onSince: Double = 0
    private var contribution: Double?
    private var brightSince: Double?

    /// Off by default: the edge light only appears when the user turns it on.
    public init(mode: Mode = .off) {
        self.mode = mode
    }

    @discardableResult
    public func update(meanLuma: Double, state: LightingState, timestamp t: Double) -> Bool {
        switch mode {
        case .on: isOn = true; return true
        case .off: isOn = false; return false
        case .auto: break
        }
        if !isOn {
            if state == .dark {
                isOn = true
                baseline = meanLuma
                onSince = t
                contribution = nil
                brightSince = nil
            }
            return isOn
        }
        if contribution == nil && t - onSince > 1.5 {
            contribution = max(0, meanLuma - baseline)
        }
        if let c = contribution, t - onSince > 10 {
            if meanLuma - c > 90 {
                if brightSince == nil { brightSince = t }
                if let since = brightSince, t - since > 5 { isOn = false }
            } else {
                brightSince = nil
            }
        }
        return isOn
    }
}
