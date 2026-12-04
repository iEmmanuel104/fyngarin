import CoreVideo
import Foundation
import Vision

/// A hand-tracking backend. Implementations return poses in un-mirrored camera
/// space, normalized to [0, 1] with a top-left origin.
///
/// Planned extra backends (see docs/ARCHITECTURE.md): a Core ML MediaPipe
/// conversion, Ultraleap Leap Motion 2, and Luxonis OAK-D (depth).
public protocol HandTracker: AnyObject {
    var name: String { get }
    func detect(in pixelBuffer: CVPixelBuffer) throws -> [HandPose]
}

/// Apple Vision backend (`VNDetectHumanHandPoseRequest`), which runs on the Neural Engine.
public final class VisionHandTracker: HandTracker {
    public let name = "Apple Vision"
    private let request: VNDetectHumanHandPoseRequest
    private let sequenceHandler = VNSequenceRequestHandler()

    public init(maximumHandCount: Int = 2) {
        request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = maximumHandCount
    }

    public func detect(in pixelBuffer: CVPixelBuffer) throws -> [HandPose] {
        try sequenceHandler.perform([request], on: pixelBuffer, orientation: .up)
        guard let observations = request.results, !observations.isEmpty else { return [] }
        let aspect = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(max(1, CVPixelBufferGetHeight(pixelBuffer)))
        return observations.compactMap { observation in
            guard let points = try? observation.recognizedPoints(.all) else { return nil }
            var joints = [JointSample](repeating: JointSample(location: .zero, confidence: 0), count: HandJoint.allCases.count)
            for joint in HandJoint.allCases {
                guard let p = points[joint.visionName] else { continue }
                // Vision uses a bottom-left origin; convert to top-left.
                joints[joint.rawValue] = JointSample(
                    location: Point2(Double(p.location.x), 1 - Double(p.location.y)),
                    confidence: Double(p.confidence)
                )
            }
            let chirality: Chirality
            switch observation.chirality {
            case .left: chirality = .left
            case .right: chirality = .right
            default: chirality = .unknown
            }
            return HandPose(joints: joints, chirality: chirality, aspect: aspect)
        }
    }
}

extension HandJoint {
    var visionName: VNHumanHandPoseObservation.JointName {
        switch self {
        case .wrist: return .wrist
        case .thumbCMC: return .thumbCMC
        case .thumbMP: return .thumbMP
        case .thumbIP: return .thumbIP
        case .thumbTip: return .thumbTip
        case .indexMCP: return .indexMCP
        case .indexPIP: return .indexPIP
        case .indexDIP: return .indexDIP
        case .indexTip: return .indexTip
        case .middleMCP: return .middleMCP
        case .middlePIP: return .middlePIP
        case .middleDIP: return .middleDIP
        case .middleTip: return .middleTip
        case .ringMCP: return .ringMCP
        case .ringPIP: return .ringPIP
        case .ringDIP: return .ringDIP
        case .ringTip: return .ringTip
        case .littleMCP: return .littleMCP
        case .littlePIP: return .littlePIP
        case .littleDIP: return .littleDIP
        case .littleTip: return .littleTip
        }
    }
}
