import CoreVideo
import Foundation
import QuartzCore

public struct PipelineResult {
    public var timestamp: Double
    public var lighting: LightingState
    public var luma: LumaStats
    public var enhanced: Bool
    public var trackerMilliseconds: Double
    public var totalMilliseconds: Double
    /// Hands in mirrored camera space (what the user sees in a selfie view).
    public var hands: [HandPose]
    public var output: GestureOutput
    /// The frame Vision actually saw (enhanced when lighting was poor).
    public var processedBuffer: CVPixelBuffer
}

/// camera frame → lighting analysis → (enhancement) → hand tracking → mirroring → gestures.
public final class TrackingPipeline {
    public var tracker: HandTracker
    public let analyzer = LightingAnalyzer()
    public let enhancer = FrameEnhancer()
    public let engine: GestureEngine
    /// The user's base gesture settings; the engine runs a lighting-adapted copy.
    public var baseConfig: GestureConfig {
        didSet { applyProfile(force: true) }
    }
    public var mirror = true
    public var enhancementEnabled = true
    public var adaptiveProfiles = true

    private var appliedState: LightingState?

    public init(tracker: HandTracker = VisionHandTracker(), config: GestureConfig = GestureConfig()) {
        self.tracker = tracker
        self.baseConfig = config
        self.engine = GestureEngine(config: config)
    }

    private func applyProfile(force: Bool = false) {
        let state = analyzer.state
        guard force || state != appliedState else { return }
        appliedState = state
        engine.config = adaptiveProfiles ? baseConfig.adapted(to: state) : baseConfig
    }

    public func process(_ buffer: CVPixelBuffer, timestamp t: Double, suppressed: Bool) -> PipelineResult {
        let start = CACurrentMediaTime()
        let luma = LumaSampler.sample(buffer)
        let lighting = analyzer.update(luma)
        applyProfile()

        var input = buffer
        var enhanced = false
        if enhancementEnabled, lighting != .normal, lighting != .bright, let out = enhancer.enhance(buffer, for: lighting) {
            input = out
            enhanced = true
        }

        let trackStart = CACurrentMediaTime()
        var hands = (try? tracker.detect(in: input)) ?? []
        let trackerMs = (CACurrentMediaTime() - trackStart) * 1000
        if mirror { hands = hands.map { $0.mirrored() } }

        let output = engine.process(hands: hands, timestamp: t, suppressed: suppressed)
        return PipelineResult(
            timestamp: t,
            lighting: lighting,
            luma: luma,
            enhanced: enhanced,
            trackerMilliseconds: trackerMs,
            totalMilliseconds: (CACurrentMediaTime() - start) * 1000,
            hands: hands,
            output: output,
            processedBuffer: input
        )
    }
}
