import Foundation

/// 3×3 projective transform (row-major, h33 = 1).
public struct Homography: Codable, Equatable, Sendable {
    public var m: [Double]

    public init(m: [Double]) {
        precondition(m.count == 9)
        self.m = m
    }

    public static let identity = Homography(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    public func apply(_ p: Point2) -> Point2 {
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-12 else { return p }
        return Point2((m[0] * p.x + m[1] * p.y + m[2]) / w, (m[3] * p.x + m[4] * p.y + m[5]) / w)
    }

    /// Solves the homography mapping 4 `source` points to 4 `target` points (DLT).
    public static func solve(from source: [Point2], to target: [Point2]) -> Homography? {
        guard source.count == 4, target.count == 4 else { return nil }
        var a = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let (x, y) = (source[i].x, source[i].y)
            let (u, v) = (target[i].x, target[i].y)
            a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        // Gaussian elimination with partial pivoting on the 8×8 augmented system.
        for col in 0..<8 {
            var pivot = col
            for row in col + 1..<8 where abs(a[row][col]) > abs(a[pivot][col]) { pivot = row }
            guard abs(a[pivot][col]) > 1e-12 else { return nil }
            a.swapAt(col, pivot)
            for row in 0..<8 where row != col {
                let factor = a[row][col] / a[col][col]
                if factor == 0 { continue }
                for k in col..<9 { a[row][k] -= factor * a[col][k] }
            }
        }
        var h = (0..<8).map { a[$0][8] / a[$0][$0] }
        h.append(1)
        return Homography(m: h)
    }
}

public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// Maps mirrored camera-space points to normalized screen points ([0, 1], top-left).
///
/// Without calibration an "active zone" (the comfortable reach area in front of
/// the camera) is stretched to the full screen, the same absolute mapping a
/// touchscreen uses. With calibration a homography fitted from 4 targets is used.
public struct ScreenMapper: Codable, Equatable, Sendable {
    public var activeZone: NormalizedRect
    public var calibration: Homography?

    public init(activeZone: NormalizedRect = NormalizedRect(x: 0.2, y: 0.12, width: 0.6, height: 0.6), calibration: Homography? = nil) {
        self.activeZone = activeZone
        self.calibration = calibration
    }

    public func map(_ p: Point2) -> Point2 {
        if let calibration {
            return calibration.apply(p).clamped()
        }
        let z = activeZone
        return Point2((p.x - z.x) / z.width, (p.y - z.y) / z.height).clamped()
    }

    /// Scales a camera-space distance to screen-normalized units (for drag slop / overlays).
    public var gain: Double { 1 / max(activeZone.width, 0.01) }

    /// Screen targets used for 4-point calibration (inset so they're reachable).
    public static let calibrationTargets: [Point2] = [
        Point2(0.1, 0.1), Point2(0.9, 0.1), Point2(0.9, 0.9), Point2(0.1, 0.9),
    ]
}
