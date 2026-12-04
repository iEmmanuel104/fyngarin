import Foundation

public enum HandPreference: String, Codable, CaseIterable, Sendable {
    case right, left, any
}

/// Tunable thresholds. Hand measures are ratios of palm length (`HandPose.scale`),
/// so they don't change with distance from the camera.
public struct GestureConfig: Codable, Equatable, Sendable {
    /// Thumb–index distance / palm length below which a pinch starts…
    public var pinchEnter = 0.22
    /// …and above which it ends (hysteresis gap prevents chattering clicks).
    public var pinchExit = 0.32
    /// Ratio treated as "fully open" when drawing the pinch-progress ring.
    public var pinchOpen = 0.75
    public var minJointConfidence = 0.3
    /// Movement (image-height units) that turns a pending pinch into a drag.
    public var dragSlop = 0.012
    public var longPressDuration = 0.6
    /// On pinch onset the touch lands where the cursor was this long ago, so the
    /// fingers closing doesn't drag the click point.
    public var clickLookback = 0.08
    /// Tracking dropouts shorter than this are bridged.
    public var lostGrace = 0.15
    /// Hold a fist this long to pause/resume control.
    public var clutchHold = 1.0
    /// Scroll pixels per image-height of finger travel.
    public var scrollGain = 2600.0
    public var momentumDecay = 5.0
    public var momentumMinSpeed = 40.0
    public var filterMinCutoff = 1.0
    public var filterBeta = 6.0

    // Which gestures are active (set from the user's bindings).
    public var dragEnabled = true
    public var scrollEnabled = true
    /// Two hands pinching and spreading/closing = zoom.
    public var zoomEnabled = true
    /// Open-hand flicks; off by default because fast pointer moves can look like swipes.
    public var swipesEnabled = false
    public var palmHoldEnabled = false
    /// Fist hold pauses/resumes (true) or is reported as a bindable `.fistHold` gesture (false).
    public var fistTogglesPause = true

    /// Palm travel (image-height units) within `swipeWindow` that counts as a swipe.
    public var swipeDistance = 0.25
    public var swipeWindow = 0.3
    public var swipeCooldown = 0.8
    public var palmHoldDuration = 1.0
    /// Hand-distance ratio per zoom step.
    public var zoomStep = 1.18

    public init() {}

    /// Lighting-adaptive profile: in poor light landmarks are noisier, so smooth
    /// more, widen the pinch hysteresis and require more deliberate movement.
    public func adapted(to state: LightingState) -> GestureConfig {
        var c = self
        switch state {
        case .normal, .bright:
            break
        case .dim, .backlit:
            c.filterMinCutoff *= 0.8
            c.pinchEnter += 0.02
            c.pinchExit += 0.04
            c.dragSlop *= 1.25
            c.minJointConfidence = min(c.minJointConfidence, 0.25)
        case .dark:
            c.filterMinCutoff *= 0.6
            c.filterBeta *= 0.8
            c.pinchEnter += 0.03
            c.pinchExit += 0.06
            c.dragSlop *= 1.5
            c.longPressDuration += 0.1
            c.lostGrace += 0.1
            c.minJointConfidence = min(c.minJointConfidence, 0.25)
        }
        return c
    }
}

public enum ScrollPhase: String, Codable, Sendable { case began, changed, ended }
public enum MomentumPhase: String, Codable, Sendable { case began, changed, ended }

/// Output events. Points are in mirrored camera space; the ScreenMapper turns
/// them into screen coordinates. Scroll deltas are in screen pixels with
/// touch semantics (content follows the fingers).
public enum GestureEvent: Equatable, Sendable {
    case hover(Point2)
    case touchDown(Point2)
    case touchMove(Point2)
    case touchUp(Point2)
    case click(Point2)
    case rightClick(Point2)
    case scroll(dx: Double, dy: Double, phase: ScrollPhase)
    case scrollMomentum(dx: Double, dy: Double, phase: MomentumPhase)
    case clutch(paused: Bool)
    /// A discrete, bindable gesture (swipe, palm hold, fist hold when not used as the clutch).
    case gesture(GestureTrigger, Point2)
    /// Two-hand zoom: +1 = spread (zoom in), -1 = pinch together (zoom out).
    case zoom(steps: Int)
}

public enum InteractionState: String, Codable, Sendable {
    case idle, hovering, pinchPending, dragging, longPressed, scrolling, zooming, paused, suppressed

    public var label: String {
        switch self {
        case .idle: return "No hand"
        case .hovering: return "Hovering"
        case .pinchPending: return "Pinch"
        case .dragging: return "Dragging"
        case .longPressed: return "Long press"
        case .scrolling: return "Scrolling"
        case .zooming: return "Zooming"
        case .paused: return "Paused"
        case .suppressed: return "Yielding to keyboard/mouse"
        }
    }
}

public struct GestureOutput: Sendable {
    public var state: InteractionState
    /// Cursor in mirrored camera space (nil when no hand).
    public var cursor: Point2?
    /// 0 = fingers open, 1 = pinched.
    public var pinchStrength: Double
    public var events: [GestureEvent]
    public var hand: HandPose?
}

struct HandFeatures {
    var scale: Double
    var pinchRatio: Double
    var pinchPoint: Point2
    var scrollAnchor: Point2
    var isFist: Bool
    var isTwoFinger: Bool
    /// All five fingers out: used for swipes and palm hold.
    var isOpenPalm: Bool
    /// Middle of the palm in aspect-corrected units (x scaled by aspect).
    var palmCenter: Point2

    init?(_ hand: HandPose) {
        let scale = hand.scale
        guard scale > 0.02 else { return nil }
        self.scale = scale
        pinchRatio = hand.metricDistance(.thumbTip, .indexTip) / scale
        pinchPoint = hand.point(.thumbTip).midpoint(hand.point(.indexTip))
        scrollAnchor = hand.point(.indexTip).midpoint(hand.point(.middleTip))

        func extended(_ pip: HandJoint, _ tip: HandJoint) -> Bool {
            hand.metricDistance(.wrist, tip) > hand.metricDistance(.wrist, pip) * 1.15
        }
        let index = extended(.indexPIP, .indexTip)
        let middle = extended(.middlePIP, .middleTip)
        let ring = extended(.ringPIP, .ringTip)
        let little = extended(.littlePIP, .littleTip)
        isFist = !index && !middle && !ring && !little
        let tipsTogether = hand.metricDistance(.indexTip, .middleTip) / scale < 0.4
        isTwoFinger = index && middle && !ring && !little && tipsTogether && pinchRatio > 0.45
        let thumbOut = hand.metricDistance(.thumbTip, .indexMCP) / scale > 0.5
        isOpenPalm = index && middle && ring && little && thumbOut
        let c = hand.point(.wrist).midpoint(hand.point(.middleMCP))
        palmCenter = Point2(c.x * hand.aspect, c.y)
    }
}

/// Turns a stream of hand poses into touch-like pointer events.
///
/// Tap = pinch + release, drag = pinch + move, long press = pinch + hold,
/// scroll = index + middle together, clutch = hold a fist.
/// Left-button-down is deferred until the pinch resolves into a tap, drag or
/// long press, so a long press never leaks a left click.
public final class GestureEngine {
    public var config: GestureConfig {
        didSet {
            cursorFilter.setParameters(minCutoff: config.filterMinCutoff, beta: config.filterBeta)
            scrollFilter.setParameters(minCutoff: config.filterMinCutoff * 1.5, beta: config.filterBeta)
        }
    }
    public var handPreference: HandPreference = .right
    public private(set) var isPaused = false
    public private(set) var state: InteractionState = .idle

    private var cursorFilter: OneEuroFilter2D
    private var scrollFilter: OneEuroFilter2D
    private var history: [(t: Double, p: Point2)] = []
    private var lastSeen = -Double.infinity
    private var lastTimestamp: Double?
    private var lastCursor: Point2?
    private var lastPinchStrength = 0.0
    private var touchOrigin = Point2.zero
    private var pinchStart = 0.0
    private var lastScrollAnchor: Point2?
    private var scrollVelocity = Point2.zero
    private var scrollEnterFrames = 0
    private var scrollExitFrames = 0
    private var scrollBegan = false
    private var momentum: Point2?
    private var fistSince: Double?
    private var clutchFired = false
    private var palmHistory: [(t: Double, p: Point2)] = []
    private var lastSwipeTime = -Double.infinity
    private var palmHoldStart: (t: Double, p: Point2)?
    private var palmHoldFired = false
    private var zoomBase: Double?
    /// After a zoom or cancelled pinch, ignore the pinch until the fingers open again.
    private var awaitingRelease = false

    public init(config: GestureConfig = GestureConfig()) {
        self.config = config
        cursorFilter = OneEuroFilter2D(minCutoff: config.filterMinCutoff, beta: config.filterBeta)
        scrollFilter = OneEuroFilter2D(minCutoff: config.filterMinCutoff * 1.5, beta: config.filterBeta)
    }

    public func reset() {
        state = isPaused ? .paused : .idle
        cursorFilter.reset()
        scrollFilter.reset()
        history.removeAll()
        lastCursor = nil
        lastScrollAnchor = nil
        momentum = nil
        fistSince = nil
        clutchFired = false
        scrollEnterFrames = 0
        scrollExitFrames = 0
        palmHistory.removeAll()
        palmHoldStart = nil
        palmHoldFired = false
        zoomBase = nil
        awaitingRelease = false
    }

    /// Programmatic pause (menu / kill switch). Returns events that end any interaction.
    public func setPaused(_ paused: Bool) -> [GestureEvent] {
        guard paused != isPaused else { return [] }
        var events = paused ? endInteraction() + stopMomentum() : []
        isPaused = paused
        state = paused ? .paused : .idle
        events.append(.clutch(paused: paused))
        return events
    }

    public func process(hands: [HandPose], timestamp t: Double, suppressed: Bool = false) -> GestureOutput {
        let dt = lastTimestamp.map { max(0, t - $0) } ?? 0
        lastTimestamp = t
        var events: [GestureEvent] = []

        // Scroll momentum keeps coasting regardless of the hand.
        if state != .scrolling { events += stepMomentum(dt: dt) }

        if suppressed {
            events += endInteraction() + stopMomentum()
            state = isPaused ? .paused : .suppressed
            cursorFilter.reset()
            history.removeAll()
            return GestureOutput(state: state, cursor: nil, pinchStrength: 0, events: events, hand: nil)
        }

        if let zoomOutput = processZoom(hands: hands, timestamp: t, pending: &events) {
            return zoomOutput
        }

        guard let hand = selectHand(hands), let f = HandFeatures(hand) else {
            if t - lastSeen <= config.lostGrace {
                return GestureOutput(state: state, cursor: lastCursor, pinchStrength: lastPinchStrength, events: events, hand: nil)
            }
            events += endInteraction()
            state = isPaused ? .paused : .idle
            cursorFilter.reset()
            scrollFilter.reset()
            history.removeAll()
            lastCursor = nil
            fistSince = nil
            clutchFired = false
            return GestureOutput(state: state, cursor: nil, pinchStrength: 0, events: events, hand: nil)
        }
        lastSeen = t

        // Clutch: hold a fist to toggle pause.
        if f.isFist {
            if fistSince == nil { fistSince = t }
            if let since = fistSince, !clutchFired, t - since >= config.clutchHold {
                clutchFired = true
                if config.fistTogglesPause {
                    if !isPaused { events += endInteraction() + stopMomentum() }
                    isPaused.toggle()
                    state = isPaused ? .paused : .hovering
                    events.append(.clutch(paused: isPaused))
                } else if !isPaused {
                    events.append(.gesture(.fistHold, lastCursor ?? f.pinchPoint))
                }
            }
        } else {
            fistSince = nil
            clutchFired = false
        }

        let cursor = cursorFilter.filter(f.pinchPoint, timestamp: t)
        history.append((t, cursor))
        history.removeAll { t - $0.t > 0.5 }
        let strength = min(1, max(0, (config.pinchOpen - f.pinchRatio) / (config.pinchOpen - config.pinchEnter)))
        lastPinchStrength = strength

        if isPaused {
            state = .paused
            lastCursor = cursor
            return GestureOutput(state: state, cursor: cursor, pinchStrength: strength, events: events, hand: hand)
        }

        var shownCursor = cursor
        switch state {
        case .idle, .suppressed, .paused, .hovering, .zooming:
            state = .hovering
            if awaitingRelease && f.pinchRatio > config.pinchExit { awaitingRelease = false }
            if f.pinchRatio < config.pinchEnter && !f.isFist && !awaitingRelease {
                events += stopMomentum()
                touchOrigin = pointAt(t - config.clickLookback) ?? cursor
                pinchStart = t
                state = .pinchPending
                shownCursor = touchOrigin
            } else if f.isTwoFinger && config.scrollEnabled {
                scrollEnterFrames += 1
                if scrollEnterFrames >= 2 {
                    events += stopMomentum()
                    state = .scrolling
                    scrollFilter.reset()
                    lastScrollAnchor = scrollFilter.filter(f.scrollAnchor, timestamp: t)
                    scrollVelocity = .zero
                    scrollExitFrames = 0
                    scrollBegan = false
                }
            } else {
                scrollEnterFrames = 0
                if lastCursor.map({ $0.distance(to: cursor) > 1e-4 }) ?? true {
                    events.append(.hover(cursor))
                }
                if let swipe = detectSwipe(f, timestamp: t) { events.append(.gesture(swipe, cursor)) }
                if detectPalmHold(f, timestamp: t) { events.append(.gesture(.palmHold, cursor)) }
            }

        case .pinchPending:
            shownCursor = touchOrigin
            if f.isFist {
                state = .hovering
            } else if f.pinchRatio > config.pinchExit {
                events.append(.click(touchOrigin))
                state = .hovering
            } else if hand.metricDistance(cursor, touchOrigin) > config.dragSlop {
                if config.dragEnabled {
                    events.append(.touchDown(touchOrigin))
                    events.append(.touchMove(cursor))
                    state = .dragging
                    shownCursor = cursor
                } else if hand.metricDistance(cursor, touchOrigin) > config.dragSlop * 4 {
                    // Dragging is off: a pinch that wanders far is cancelled, not clicked.
                    state = .hovering
                    awaitingRelease = true
                    shownCursor = cursor
                }
            } else if t - pinchStart >= config.longPressDuration {
                events.append(.rightClick(touchOrigin))
                state = .longPressed
            }

        case .dragging:
            if f.pinchRatio > config.pinchExit {
                events.append(.touchUp(cursor))
                state = .hovering
            } else {
                events.append(.touchMove(cursor))
            }

        case .longPressed:
            shownCursor = touchOrigin
            if f.pinchRatio > config.pinchExit { state = .hovering }

        case .scrolling:
            shownCursor = lastCursor ?? cursor
            if f.isTwoFinger {
                scrollExitFrames = 0
                let anchor = scrollFilter.filter(f.scrollAnchor, timestamp: t)
                if let last = lastScrollAnchor {
                    let dx = (anchor.x - last.x) * hand.aspect * config.scrollGain
                    let dy = (anchor.y - last.y) * config.scrollGain
                    if !scrollBegan {
                        events.append(.scroll(dx: 0, dy: 0, phase: .began))
                        scrollBegan = true
                    }
                    if abs(dx) + abs(dy) > 0.3 {
                        events.append(.scroll(dx: dx, dy: dy, phase: .changed))
                    }
                    if dt > 0 {
                        let v = Point2(dx / dt, dy / dt)
                        scrollVelocity = scrollVelocity * 0.6 + v * 0.4
                    }
                }
                lastScrollAnchor = anchor
            } else {
                scrollExitFrames += 1
                if scrollExitFrames >= 3 {
                    if scrollBegan { events.append(.scroll(dx: 0, dy: 0, phase: .ended)) }
                    if scrollVelocity.length > config.momentumMinSpeed * 2 {
                        momentum = scrollVelocity
                        events.append(.scrollMomentum(dx: 0, dy: 0, phase: .began))
                    }
                    state = .hovering
                    scrollEnterFrames = 0
                    lastScrollAnchor = nil
                    cursorFilter.reset()
                    history.removeAll()
                }
            }
        }

        lastCursor = shownCursor
        return GestureOutput(state: state, cursor: shownCursor, pinchStrength: strength, events: events, hand: hand)
    }

    // MARK: - Helpers

    private func selectHand(_ hands: [HandPose]) -> HandPose? {
        let usable = usableHands(hands)
        guard !usable.isEmpty else { return nil }
        if handPreference != .any {
            let wanted: Chirality = handPreference == .right ? .right : .left
            if let match = usable.filter({ $0.chirality == wanted }).max(by: { $0.meanConfidence < $1.meanConfidence }) {
                return match
            }
        }
        return usable.max(by: { $0.meanConfidence < $1.meanConfidence })
    }

    private func pointAt(_ time: Double) -> Point2? {
        history.last(where: { $0.t <= time })?.p ?? history.first?.p
    }

    private func endInteraction() -> [GestureEvent] {
        var events: [GestureEvent] = []
        switch state {
        case .dragging:
            events.append(.touchUp(lastCursor ?? touchOrigin))
        case .scrolling:
            if scrollBegan { events.append(.scroll(dx: 0, dy: 0, phase: .ended)) }
            lastScrollAnchor = nil
        default:
            break
        }
        if state != .paused { state = .idle }
        return events
    }

    private func usableHands(_ hands: [HandPose]) -> [HandPose] {
        let keyJoints: [HandJoint] = [.wrist, .thumbTip, .indexTip, .indexMCP, .middleMCP]
        return hands.filter { hand in keyJoints.allSatisfy { hand.confidence($0) >= config.minJointConfidence } }
    }

    /// Two-hand pinch zoom. Returns an output while zooming, nil to continue single-hand processing.
    private func processZoom(hands: [HandPose], timestamp t: Double, pending events: inout [GestureEvent]) -> GestureOutput? {
        guard config.zoomEnabled, !isPaused else { return nil }
        let pair = usableHands(hands).sorted { $0.meanConfidence > $1.meanConfidence }.prefix(2)
        let features = pair.compactMap(HandFeatures.init)
        let threshold = state == .zooming ? config.pinchExit : config.pinchEnter
        guard features.count == 2, features.allSatisfy({ $0.pinchRatio < threshold }), let first = pair.first else {
            if state == .zooming {
                state = .hovering
                zoomBase = nil
                awaitingRelease = true
                cursorFilter.reset()
                history.removeAll()
            }
            return nil
        }
        let distance = first.metricDistance(features[0].pinchPoint, features[1].pinchPoint)
        if state != .zooming {
            // Leaving a one-hand interaction quietly: a pending pinch must not click.
            if state == .dragging || state == .scrolling { events += endInteraction() }
            events += stopMomentum()
            state = .zooming
            zoomBase = distance
        } else if let base = zoomBase, base > 0 {
            let ratio = distance / base
            if ratio > config.zoomStep {
                events.append(.zoom(steps: 1))
                zoomBase = distance
            } else if ratio < 1 / config.zoomStep {
                events.append(.zoom(steps: -1))
                zoomBase = distance
            }
        }
        lastSeen = t
        return GestureOutput(state: .zooming, cursor: lastCursor, pinchStrength: 1, events: events, hand: first)
    }

    private func detectSwipe(_ f: HandFeatures, timestamp t: Double) -> GestureTrigger? {
        guard config.swipesEnabled, f.isOpenPalm else {
            palmHistory.removeAll()
            return nil
        }
        palmHistory.append((t, f.palmCenter))
        palmHistory.removeAll { t - $0.t > config.swipeWindow }
        guard t - lastSwipeTime > config.swipeCooldown, let first = palmHistory.first else { return nil }
        let dx = f.palmCenter.x - first.p.x
        let dy = f.palmCenter.y - first.p.y
        var result: GestureTrigger?
        if abs(dx) > config.swipeDistance && abs(dx) > 1.8 * abs(dy) {
            result = dx > 0 ? .swipeRight : .swipeLeft
        } else if abs(dy) > config.swipeDistance && abs(dy) > 1.8 * abs(dx) {
            result = dy > 0 ? .swipeDown : .swipeUp
        }
        if result != nil {
            lastSwipeTime = t
            palmHistory.removeAll()
            palmHoldStart = nil
        }
        return result
    }

    private func detectPalmHold(_ f: HandFeatures, timestamp t: Double) -> Bool {
        guard config.palmHoldEnabled, f.isOpenPalm else {
            palmHoldStart = nil
            palmHoldFired = false
            return false
        }
        guard let start = palmHoldStart else {
            palmHoldStart = (t, f.palmCenter)
            return false
        }
        if start.p.distance(to: f.palmCenter) > 0.04 {
            palmHoldStart = (t, f.palmCenter)
            return false
        }
        if !palmHoldFired && t - start.t >= config.palmHoldDuration {
            palmHoldFired = true
            return true
        }
        return false
    }

    private func stopMomentum() -> [GestureEvent] {
        guard momentum != nil else { return [] }
        momentum = nil
        return [.scrollMomentum(dx: 0, dy: 0, phase: .ended)]
    }

    private func stepMomentum(dt: Double) -> [GestureEvent] {
        guard var v = momentum, dt > 0 else { return [] }
        v = v * exp(-config.momentumDecay * dt)
        if v.length < config.momentumMinSpeed {
            momentum = nil
            return [.scrollMomentum(dx: 0, dy: 0, phase: .ended)]
        }
        momentum = v
        return [.scrollMomentum(dx: v.x * dt, dy: v.y * dt, phase: .changed)]
    }
}
