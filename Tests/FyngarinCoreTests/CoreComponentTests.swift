import XCTest

@testable import FyngarinCore

final class OneEuroFilterTests: XCTestCase {
    func testConstantInputPassesThrough() {
        var f = OneEuroFilter()
        var out = 0.0
        for i in 0..<60 { out = f.filter(0.5, timestamp: Double(i) / 60) }
        XCTAssertEqual(out, 0.5, accuracy: 1e-9)
    }

    func testJitterIsReduced() {
        var f = OneEuroFilter(minCutoff: 1.0, beta: 6.0)
        var raw: [Double] = []
        var filtered: [Double] = []
        var seed: UInt64 = 42
        for i in 0..<240 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = (Double(seed >> 33) / Double(1 << 31) - 0.5) * 0.004
            raw.append(0.5 + noise)
            filtered.append(f.filter(0.5 + noise, timestamp: Double(i) / 60))
        }
        func variance(_ v: [Double]) -> Double {
            let tail = v.suffix(180)
            let mean = tail.reduce(0, +) / Double(tail.count)
            return tail.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(tail.count)
        }
        XCTAssertLessThan(variance(filtered), variance(raw) * 0.25)
    }

    func testFastMotionHasLowLag() {
        var f = OneEuroFilter(minCutoff: 1.0, beta: 6.0)
        var out = 0.0
        var input = 0.0
        for i in 0..<30 {
            input = Double(i) * 0.02  // 1.2 units/s
            out = f.filter(input, timestamp: Double(i) / 60)
        }
        XCTAssertLessThan(abs(input - out), 0.05)
    }
}

final class MappingTests: XCTestCase {
    func testHomographyRecoversKnownTransform() {
        let truth = Homography(m: [1.2, 0.1, -0.05, -0.08, 1.1, 0.02, 0.15, -0.1, 1])
        let src = [Point2(0.2, 0.2), Point2(0.8, 0.25), Point2(0.75, 0.8), Point2(0.25, 0.75)]
        let dst = src.map(truth.apply)
        guard let solved = Homography.solve(from: src, to: dst) else { return XCTFail("no solution") }
        for (a, b) in zip(solved.m, truth.m) { XCTAssertEqual(a, b, accuracy: 1e-6) }
        let probe = Point2(0.4, 0.6)
        XCTAssertEqual(solved.apply(probe).x, truth.apply(probe).x, accuracy: 1e-9)
    }

    func testDegenerateCalibrationFails() {
        let same = [Point2](repeating: Point2(0.5, 0.5), count: 4)
        XCTAssertNil(Homography.solve(from: same, to: ScreenMapper.calibrationTargets))
    }

    func testActiveZoneStretchesToScreenAndClamps() {
        let mapper = ScreenMapper(activeZone: NormalizedRect(x: 0.2, y: 0.1, width: 0.6, height: 0.5))
        XCTAssertEqual(mapper.map(Point2(0.2, 0.1)), Point2(0, 0))
        XCTAssertEqual(mapper.map(Point2(0.8, 0.6)).x, 1, accuracy: 1e-9)
        XCTAssertEqual(mapper.map(Point2(0.5, 0.35)).x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mapper.map(Point2(0.0, 0.9)), Point2(0, 1))
    }

    func testCalibratedMapperHitsTargets() {
        let measured = [Point2(0.3, 0.2), Point2(0.72, 0.22), Point2(0.7, 0.6), Point2(0.28, 0.58)]
        let h = Homography.solve(from: measured, to: ScreenMapper.calibrationTargets)!
        let mapper = ScreenMapper(calibration: h)
        for (m, target) in zip(measured, ScreenMapper.calibrationTargets) {
            XCTAssertEqual(mapper.map(m).x, target.x, accuracy: 1e-6)
            XCTAssertEqual(mapper.map(m).y, target.y, accuracy: 1e-6)
        }
    }
}

final class LightingTests: XCTestCase {
    func stats(_ mean: Double, center: Double? = nil, border: Double? = nil, p95: Double? = nil) -> LumaStats {
        LumaStats(
            mean: mean, p05: max(0, mean - 30), p95: p95 ?? min(255, mean + 30), centerMean: center ?? mean, borderMean: border ?? mean)
    }

    func testClassification() {
        XCTAssertEqual(LightingAnalyzer.classify(stats(20), current: .normal), .dark)
        XCTAssertEqual(LightingAnalyzer.classify(stats(60), current: .normal), .dim)
        XCTAssertEqual(LightingAnalyzer.classify(stats(120), current: .normal), .normal)
        XCTAssertEqual(LightingAnalyzer.classify(stats(200), current: .normal), .bright)
        XCTAssertEqual(LightingAnalyzer.classify(stats(120, center: 70, border: 160, p95: 250), current: .normal), .backlit)
    }

    func testHysteresisBand() {
        // 38 is above the dark threshold (35) but inside the band when already dark.
        XCTAssertEqual(LightingAnalyzer.classify(stats(38), current: .dark), .dark)
        XCTAssertEqual(LightingAnalyzer.classify(stats(38), current: .dim), .dim)
    }

    func testDebounceRequiresSustainedChange() {
        let analyzer = LightingAnalyzer(requiredFrames: 5)
        for _ in 0..<20 { analyzer.update(stats(120)) }
        XCTAssertEqual(analyzer.state, .normal)
        for _ in 0..<3 { analyzer.update(stats(10)) }
        XCTAssertEqual(analyzer.state, .normal, "a brief dip must not switch state")
        for _ in 0..<30 { analyzer.update(stats(10)) }
        XCTAssertEqual(analyzer.state, .dark)
    }

    func testLumaStatsFromGrid() {
        // Bright border, dark center → backlit-like stats.
        let w = 8, h = 8
        var samples = [UInt8](repeating: 240, count: w * h)
        for y in 2..<6 { for x in 2..<6 { samples[y * w + x] = 40 } }
        let s = LumaStats.compute(samples: samples, width: w, height: h)
        XCTAssertEqual(s.centerMean, 40, accuracy: 1e-9)
        XCTAssertEqual(s.borderMean, 240, accuracy: 1e-9)
        XCTAssertEqual(s.p95, 240)
    }

    func testEdgeLightAutoLearnsItsContribution() {
        let c = EdgeLightController(mode: .auto)
        XCTAssertTrue(c.update(meanLuma: 20, state: .dark, timestamp: 0))
        // Edge light adds ~40 luma; scene now reads "dim/normal" but ambient is still dark.
        for i in 1...200 { c.update(meanLuma: 60, state: .dim, timestamp: Double(i) * 0.1) }
        XCTAssertTrue(c.isOn, "must not switch off just because its own light brightened the scene")
        // Real ambient light arrives (+80 on top of the edge light).
        for i in 201...400 { c.update(meanLuma: 140, state: .normal, timestamp: Double(i) * 0.1) }
        XCTAssertFalse(c.isOn)
    }

    func testEdgeLightIsOffByDefaultEvenInTheDark() {
        let c = EdgeLightController()
        XCTAssertEqual(c.mode, .off)
        for i in 0..<100 { c.update(meanLuma: 5, state: .dark, timestamp: Double(i) * 0.1) }
        XCTAssertFalse(c.isOn, "the edge light must never appear unless the user turns it on")
    }

    func testEdgeLightManualModes() {
        let c = EdgeLightController(mode: .on)
        XCTAssertTrue(c.update(meanLuma: 200, state: .bright, timestamp: 0))
        c.mode = .off
        XCTAssertFalse(c.update(meanLuma: 5, state: .dark, timestamp: 1))
    }
}

final class ReplayTests: XCTestCase {
    func testRecordedFramesRoundTripAndReplayDeterministically() throws {
        var frames: [HandFrame] = []
        var t = 0.0
        func add(_ n: Int, _ pose: SyntheticPose, lighting: LightingState = .normal) {
            for _ in 0..<n {
                t += 1.0 / 60
                frames.append(
                    HandFrame(
                        timestamp: t, hands: [SyntheticHands.hand(at: Point2(0.5, 0.5), pose: pose)], lighting: lighting, meanLuma: 120))
            }
        }
        add(10, .point(pinchRatio: 0.8))
        add(5, .point(pinchRatio: 0.1))
        add(5, .point(pinchRatio: 0.8))
        add(10, .point(pinchRatio: 0.8), lighting: .dark)
        add(5, .point(pinchRatio: 0.1), lighting: .dark)
        add(6, .point(pinchRatio: 0.8), lighting: .dark)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fyngarin-tests-\(UUID().uuidString)")
        let recorder = SessionRecorder()
        let url = try recorder.start(directory: dir, label: "test")
        frames.forEach(recorder.append)
        recorder.stop()
        let loaded = try SessionRecorder.load(url)
        XCTAssertEqual(loaded, frames)

        let events = ReplayRunner.run(loaded)
        XCTAssertEqual(
            events.filter {
                if case .click = $0 { return true }; return false
            }.count, 2)
        XCTAssertEqual(events, ReplayRunner.run(frames))
        try? FileManager.default.removeItem(at: dir)
    }
}
