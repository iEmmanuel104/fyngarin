@testable import FyngarinCore

/// Builds anatomically plausible synthetic hands for deterministic gesture tests.
/// Local layout is in palm-length units (wrist at y=1, middle knuckle at origin, y down).
enum SyntheticPose {
    case point(pinchRatio: Double)
    case fist
    case twoFinger
    case openPalm
}

enum SyntheticHands {
    static let pinchLocal = Point2(-0.55, -0.35)

    static func hand(at p: Point2, pose: SyntheticPose, scale s: Double = 0.15, confidence: Double = 0.9, chirality: Chirality = .right)
        -> HandPose
    {
        let origin = p - pinchLocal * s
        var local = [Point2](repeating: .zero, count: 21)
        func set(_ j: HandJoint, _ x: Double, _ y: Double) { local[j.rawValue] = Point2(x, y) }

        set(.wrist, 0, 1)
        set(.thumbCMC, -0.3, 0.8)
        set(.indexMCP, -0.25, 0.05)
        set(.middleMCP, 0, 0)
        set(.ringMCP, 0.22, 0.05)
        set(.littleMCP, 0.42, 0.15)
        // Ring + little curled in every pose.
        set(.ringPIP, 0.22, -0.2); set(.ringDIP, 0.2, -0.05); set(.ringTip, 0.18, 0.1)
        set(.littlePIP, 0.42, -0.05); set(.littleDIP, 0.4, 0.1); set(.littleTip, 0.38, 0.2)

        switch pose {
        case .point(let r):
            set(.thumbMP, -0.45, 0.55); set(.thumbIP, -0.6, 0.15)
            set(.thumbTip, pinchLocal.x - r / 2, pinchLocal.y)
            set(.indexPIP, -0.35, -0.2); set(.indexDIP, -0.4, -0.3)
            set(.indexTip, pinchLocal.x + r / 2, pinchLocal.y)
            set(.middlePIP, 0, -0.35); set(.middleDIP, 0, -0.6); set(.middleTip, 0, -0.8)
        case .fist:
            set(.thumbMP, -0.35, 0.55); set(.thumbIP, -0.2, 0.35); set(.thumbTip, -0.05, 0.2)
            set(.indexPIP, -0.25, -0.2); set(.indexDIP, -0.22, -0.05); set(.indexTip, -0.2, 0.1)
            set(.middlePIP, 0, -0.25); set(.middleDIP, 0, -0.1); set(.middleTip, 0, 0.05)
        case .openPalm:
            set(.thumbMP, -0.5, 0.55); set(.thumbIP, -0.7, 0.3); set(.thumbTip, -0.85, 0.1)
            set(.indexPIP, -0.3, -0.35); set(.indexDIP, -0.3, -0.6); set(.indexTip, -0.3, -0.8)
            set(.middlePIP, 0, -0.35); set(.middleDIP, 0, -0.6); set(.middleTip, 0, -0.8)
            set(.ringPIP, 0.22, -0.3); set(.ringDIP, 0.23, -0.5); set(.ringTip, 0.24, -0.7)
            set(.littlePIP, 0.45, -0.1); set(.littleDIP, 0.48, -0.3); set(.littleTip, 0.5, -0.5)
        case .twoFinger:
            set(.thumbMP, -0.5, 0.55); set(.thumbIP, -0.7, 0.35); set(.thumbTip, -0.8, 0.2)
            set(.indexPIP, -0.2, -0.35); set(.indexDIP, -0.17, -0.6); set(.indexTip, -0.12, -0.8)
            set(.middlePIP, 0, -0.35); set(.middleDIP, 0.03, -0.6); set(.middleTip, 0.05, -0.8)
        }
        let joints = local.map { JointSample(location: origin + $0 * s, confidence: confidence) }
        return HandPose(joints: joints, chirality: chirality, aspect: 1.0)
    }
}

/// Drives an engine with a scripted sequence at 60 fps.
final class Script {
    let engine: GestureEngine
    private(set) var t = 0.0
    private(set) var events: [GestureEvent] = []
    let dt = 1.0 / 60.0

    init(config: GestureConfig = GestureConfig()) {
        engine = GestureEngine(config: config)
        engine.handPreference = .any
    }

    @discardableResult
    func run(frames: Int, suppressed: Bool = false, _ hands: (Int) -> [HandPose]) -> GestureOutput? {
        var last: GestureOutput?
        for i in 0..<frames {
            t += dt
            let out = engine.process(hands: hands(i), timestamp: t, suppressed: suppressed)
            events += out.events
            last = out
        }
        return last
    }

    func count(_ predicate: (GestureEvent) -> Bool) -> Int { events.filter(predicate).count }

    var clicks: Int {
        count {
            if case .click = $0 { return true }; return false
        }
    }
    var rightClicks: Int {
        count {
            if case .rightClick = $0 { return true }; return false
        }
    }
    var touchDowns: Int {
        count {
            if case .touchDown = $0 { return true }; return false
        }
    }
    var touchUps: Int {
        count {
            if case .touchUp = $0 { return true }; return false
        }
    }
}
