import XCTest

@testable import FyngarinCore

final class GestureEngineTests: XCTestCase {
    let p = Point2(0.5, 0.5)

    func testFeaturesOfSyntheticPoses() {
        let open = HandFeatures(SyntheticHands.hand(at: p, pose: .point(pinchRatio: 0.8)))!
        XCTAssertEqual(open.pinchRatio, 0.8, accuracy: 1e-9)
        XCTAssertFalse(open.isFist)
        XCTAssertFalse(open.isTwoFinger)
        XCTAssertEqual(open.pinchPoint.x, p.x, accuracy: 1e-9)

        let fist = HandFeatures(SyntheticHands.hand(at: p, pose: .fist))!
        XCTAssertTrue(fist.isFist)

        let two = HandFeatures(SyntheticHands.hand(at: p, pose: .twoFinger))!
        XCTAssertTrue(two.isTwoFinger)
        XCTAssertFalse(two.isFist)
    }

    func testHoverEmitsMovesButNoClicks() {
        let s = Script()
        let out = s.run(frames: 30) { i in [SyntheticHands.hand(at: Point2(0.4 + Double(i) * 0.005, 0.5), pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(out?.state, .hovering)
        XCTAssertGreaterThan(
            s.count {
                if case .hover = $0 { return true }; return false
            }, 10)
        XCTAssertEqual(s.clicks, 0)
        XCTAssertEqual(s.touchDowns, 0)
    }

    func testTapProducesExactlyOneClick() {
        let s = Script()
        s.run(frames: 10) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 6) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.clicks, 1)
        XCTAssertEqual(s.touchDowns, 0)
        XCTAssertEqual(s.rightClicks, 0)
    }

    func testClickLandsAtPrePinchPosition() {
        let s = Script()
        s.run(frames: 20) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 3) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        guard
            case .click(let point)? = s.events.first(where: {
                if case .click = $0 { return true }; return false
            })
        else {
            return XCTFail("no click")
        }
        XCTAssertEqual(point.x, p.x, accuracy: 0.002)
        XCTAssertEqual(point.y, p.y, accuracy: 0.002)
    }

    func testPinchAndMoveDrags() {
        let s = Script()
        s.run(frames: 10) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        let moved = s.run(frames: 30) { i in [SyntheticHands.hand(at: Point2(0.5 + Double(i) * 0.004, 0.5), pose: .point(pinchRatio: 0.1))]
        }
        XCTAssertEqual(moved?.state, .dragging)
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: Point2(0.62, 0.5), pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.touchDowns, 1)
        XCTAssertEqual(s.touchUps, 1)
        XCTAssertEqual(s.clicks, 0)
        XCTAssertGreaterThan(
            s.count {
                if case .touchMove = $0 { return true }; return false
            }, 5)
    }

    func testPinchHoldIsLongPressWithoutLeftClick() {
        let s = Script()
        s.run(frames: 10) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 50) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }  // ~0.83 s
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.rightClicks, 1)
        XCTAssertEqual(s.clicks, 0)
        XCTAssertEqual(s.touchDowns, 0)
    }

    func testHysteresisPreventsChatter() {
        let s = Script()
        s.run(frames: 10) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        // Hovering near (but above) the enter threshold must never click.
        s.run(frames: 20) { i in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: i % 2 == 0 ? 0.24 : 0.30))] }
        XCTAssertEqual(s.clicks, 0)
        // Once pinched, wobbling below the exit threshold must not release.
        s.run(frames: 3) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 16) { i in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: i % 2 == 0 ? 0.25 : 0.31))] }
        XCTAssertEqual(s.clicks, 0)
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.clicks, 1)
    }

    func testTwoFingerScrollWithMomentum() {
        let s = Script()
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 30) { i in [SyntheticHands.hand(at: Point2(0.5, 0.4 + Double(i) * 0.006), pose: .twoFinger)] }
        s.run(frames: 120) { _ in [SyntheticHands.hand(at: Point2(0.5, 0.58), pose: .point(pinchRatio: 0.8))] }

        let began = s.count {
            if case .scroll(_, _, .began) = $0 { return true }; return false
        }
        let ended = s.count {
            if case .scroll(_, _, .ended) = $0 { return true }; return false
        }
        let changedDown = s.count {
            if case .scroll(_, let dy, .changed) = $0 { return dy > 0 }; return false
        }
        let momentumBegan = s.count {
            if case .scrollMomentum(_, _, .began) = $0 { return true }; return false
        }
        let momentumEnded = s.count {
            if case .scrollMomentum(_, _, .ended) = $0 { return true }; return false
        }
        XCTAssertEqual(began, 1)
        XCTAssertEqual(ended, 1)
        XCTAssertGreaterThan(changedDown, 10)
        XCTAssertEqual(momentumBegan, 1)
        XCTAssertEqual(momentumEnded, 1)
        XCTAssertEqual(s.clicks, 0)
    }

    func testFistClutchTogglesPauseAndBlocksClicks() {
        let s = Script()
        s.run(frames: 70) { _ in [SyntheticHands.hand(at: self.p, pose: .fist)] }
        XCTAssertTrue(s.engine.isPaused)
        XCTAssertEqual(s.count { $0 == .clutch(paused: true) }, 1)
        // A tap while paused does nothing.
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.clicks, 0)
        s.run(frames: 70) { _ in [SyntheticHands.hand(at: self.p, pose: .fist)] }
        XCTAssertFalse(s.engine.isPaused)
        XCTAssertEqual(s.count { $0 == .clutch(paused: false) }, 1)
    }

    func testFistDoesNotStartPinch() {
        let s = Script()
        s.run(frames: 20) { _ in [SyntheticHands.hand(at: self.p, pose: .fist)] }
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.clicks, 0)
        XCTAssertEqual(s.rightClicks, 0)
    }

    func testLosingHandDuringDragReleasesButton() {
        let s = Script()
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 20) { i in [SyntheticHands.hand(at: Point2(0.5 + Double(i) * 0.005, 0.5), pose: .point(pinchRatio: 0.1))] }
        XCTAssertEqual(s.touchDowns, 1)
        let out = s.run(frames: 30) { _ in [] }
        XCTAssertEqual(s.touchUps, 1)
        XCTAssertEqual(out?.state, .idle)
    }

    func testShortDropoutIsBridged() {
        let s = Script()
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 20) { i in [SyntheticHands.hand(at: Point2(0.5 + Double(i) * 0.005, 0.5), pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 4) { _ in [] }  // ~67 ms dropout < lostGrace
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: Point2(0.6, 0.5), pose: .point(pinchRatio: 0.1))] }
        XCTAssertEqual(s.touchUps, 0)
        XCTAssertEqual(s.engine.state, .dragging)
    }

    func testSuppressionEndsDrag() {
        let s = Script()
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 20) { i in [SyntheticHands.hand(at: Point2(0.5 + Double(i) * 0.005, 0.5), pose: .point(pinchRatio: 0.1))] }
        let out = s.run(frames: 3, suppressed: true) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        XCTAssertEqual(s.touchUps, 1)
        XCTAssertEqual(out?.state, .suppressed)
    }

    func testLowConfidenceHandsAreIgnored() {
        let s = Script()
        let out = s.run(frames: 20) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1), confidence: 0.1)] }
        XCTAssertEqual(out?.state, .idle)
        XCTAssertTrue(s.events.isEmpty)
    }

    func testHandPreferencePicksRequestedChirality() {
        let engine = GestureEngine()
        engine.handPreference = .right
        let left = SyntheticHands.hand(at: Point2(0.2, 0.5), pose: .point(pinchRatio: 0.8), confidence: 0.95, chirality: .left)
        let right = SyntheticHands.hand(at: Point2(0.7, 0.5), pose: .point(pinchRatio: 0.8), confidence: 0.85, chirality: .right)
        let out = engine.process(hands: [left, right], timestamp: 1)
        XCTAssertEqual(out.cursor?.x ?? 0, 0.7, accuracy: 1e-6)
    }

    func testDarkProfileWidensHysteresis() {
        let base = GestureConfig()
        let dark = base.adapted(to: .dark)
        XCTAssertGreaterThan(dark.pinchExit - dark.pinchEnter, base.pinchExit - base.pinchEnter)
        XCTAssertLessThan(dark.filterMinCutoff, base.filterMinCutoff)
        XCTAssertEqual(base.adapted(to: .normal), base)
    }
}
