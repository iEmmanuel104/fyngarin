import Foundation

/// Decides which camera frames to analyse, to save energy without hurting responsiveness.
///
/// - hand active: every frame
/// - no hand for a while: about a third of frames (a hand coming back is picked up within ~100 ms)
/// - paused: about 5 fps (enough to see the fist that resumes)
/// - hot Mac or Low Power Mode: at most every other frame
public struct FrameScheduler: Sendable {
    public enum Thermal: Int, Sendable { case nominal, fair, serious, critical }

    public var idleAfter = 2.0
    private var counter = 0

    public init() {}

    /// The analysis stride for the current conditions (1 = every frame).
    public static func stride(
        handVisible: Bool, idleFor: Double, paused: Bool, thermal: Thermal, lowPower: Bool, cameraFPS: Double, idleAfter: Double = 2.0
    ) -> Int {
        var stride = 1
        if paused {
            stride = max(1, Int((cameraFPS / 5).rounded()))
        } else if !handVisible && idleFor > idleAfter {
            stride = 3
        }
        if thermal == .critical {
            stride = max(stride, 4)
        } else if thermal == .serious || lowPower {
            stride = max(stride, 2)
        }
        return stride
    }

    /// Call once per camera frame; returns true when this frame should be analysed.
    public mutating func shouldProcess(stride: Int) -> Bool {
        counter += 1
        if counter >= max(1, stride) {
            counter = 0
            return true
        }
        return false
    }
}
