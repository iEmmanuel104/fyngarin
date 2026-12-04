import Foundation

/// A 2D point. Camera-space points are normalized to [0, 1] with a top-left origin.
public struct Point2: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2(0, 0)

    public static func + (a: Point2, b: Point2) -> Point2 { Point2(a.x + b.x, a.y + b.y) }
    public static func - (a: Point2, b: Point2) -> Point2 { Point2(a.x - b.x, a.y - b.y) }
    public static func * (a: Point2, k: Double) -> Point2 { Point2(a.x * k, a.y * k) }

    public var length: Double { (x * x + y * y).squareRoot() }

    public func distance(to other: Point2) -> Double { (self - other).length }

    public func midpoint(_ other: Point2) -> Point2 { Point2((x + other.x) / 2, (y + other.y) / 2) }

    public func clamped(min lo: Double = 0, max hi: Double = 1) -> Point2 {
        Point2(Swift.min(Swift.max(x, lo), hi), Swift.min(Swift.max(y, lo), hi))
    }
}

/// The 21 hand joints, in the same order MediaPipe and Apple Vision use.
public enum HandJoint: Int, CaseIterable, Codable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Chirality: String, Codable, Sendable {
    case left, right, unknown
}

public struct JointSample: Codable, Equatable, Sendable {
    public var location: Point2
    public var confidence: Double

    public init(location: Point2, confidence: Double) {
        self.location = location
        self.confidence = confidence
    }
}

/// One detected hand. `aspect` is image width / height and is used to measure
/// distances in an isotropic space (normalized x and y have different units).
public struct HandPose: Codable, Equatable, Sendable {
    public var joints: [JointSample]
    public var chirality: Chirality
    public var aspect: Double

    public init(joints: [JointSample], chirality: Chirality = .unknown, aspect: Double = 16.0 / 9.0) {
        precondition(joints.count == HandJoint.allCases.count, "HandPose needs 21 joints")
        self.joints = joints
        self.chirality = chirality
        self.aspect = aspect
    }

    public subscript(_ joint: HandJoint) -> JointSample { joints[joint.rawValue] }

    public func point(_ joint: HandJoint) -> Point2 { joints[joint.rawValue].location }

    public func confidence(_ joint: HandJoint) -> Double { joints[joint.rawValue].confidence }

    /// Distance in "image height" units with x corrected for aspect ratio.
    public func metricDistance(_ a: HandJoint, _ b: HandJoint) -> Double {
        metricDistance(point(a), point(b))
    }

    public func metricDistance(_ a: Point2, _ b: Point2) -> Double {
        let dx = (a.x - b.x) * aspect
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Palm length (wrist to middle-finger knuckle); used to normalize all hand measures.
    public var scale: Double { metricDistance(.wrist, .middleMCP) }

    public var meanConfidence: Double {
        joints.reduce(0) { $0 + $1.confidence } / Double(joints.count)
    }

    /// Mirrors horizontally (selfie view) so moving the hand right moves the cursor right.
    public func mirrored() -> HandPose {
        var copy = self
        copy.joints = joints.map { JointSample(location: Point2(1 - $0.location.x, $0.location.y), confidence: $0.confidence) }
        return copy
    }
}

/// A recorded frame used for replay tests and backend comparisons.
public struct HandFrame: Codable, Equatable, Sendable {
    public var timestamp: Double
    public var hands: [HandPose]
    public var lighting: LightingState?
    public var meanLuma: Double?
    public var suppressed: Bool

    public init(timestamp: Double, hands: [HandPose], lighting: LightingState? = nil, meanLuma: Double? = nil, suppressed: Bool = false) {
        self.timestamp = timestamp
        self.hands = hands
        self.lighting = lighting
        self.meanLuma = meanLuma
        self.suppressed = suppressed
    }
}
