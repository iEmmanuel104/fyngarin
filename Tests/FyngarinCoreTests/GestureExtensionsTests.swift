import XCTest

@testable import FyngarinCore

final class GestureExtensionsTests: XCTestCase {
    let p = Point2(0.5, 0.5)

    func count(_ events: [GestureEvent], _ predicate: (GestureEvent) -> Bool) -> Int { events.filter(predicate).count }

    func testOpenPalmFeature() {
        let f = HandFeatures(SyntheticHands.hand(at: p, pose: .openPalm))!
        XCTAssertTrue(f.isOpenPalm)
        XCTAssertFalse(f.isFist)
        XCTAssertFalse(f.isTwoFinger)
        XCTAssertFalse(HandFeatures(SyntheticHands.hand(at: p, pose: .point(pinchRatio: 0.8)))!.isOpenPalm)
    }

    func testSwipeRightFiresOnceWhenEnabled() {
        var config = GestureConfig()
        config.swipesEnabled = true
        let s = Script(config: config)
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .openPalm)] }
        s.run(frames: 20) { i in [SyntheticHands.hand(at: Point2(0.3 + Double(i) * 0.02, 0.5), pose: .openPalm)] }
        XCTAssertEqual(
            count(s.events) {
                if case .gesture(.swipeRight, _) = $0 { return true }; return false
            }, 1)
        XCTAssertEqual(
            count(s.events) {
                if case .gesture(.swipeLeft, _) = $0 { return true }; return false
            }, 0)
        XCTAssertEqual(s.clicks, 0)
    }

    func testSwipesOffByDefault() {
        let s = Script()
        s.run(frames: 20) { i in [SyntheticHands.hand(at: Point2(0.3 + Double(i) * 0.02, 0.5), pose: .openPalm)] }
        XCTAssertEqual(
            count(s.events) {
                if case .gesture = $0 { return true }; return false
            }, 0)
    }

    func testSlowMovementIsNotASwipe() {
        var config = GestureConfig()
        config.swipesEnabled = true
        let s = Script(config: config)
        s.run(frames: 60) { i in [SyntheticHands.hand(at: Point2(0.3 + Double(i) * 0.003, 0.5), pose: .openPalm)] }
        XCTAssertEqual(
            count(s.events) {
                if case .gesture = $0 { return true }; return false
            }, 0)
    }

    func testPalmHold() {
        var config = GestureConfig()
        config.palmHoldEnabled = true
        let s = Script(config: config)
        s.run(frames: 75) { _ in [SyntheticHands.hand(at: self.p, pose: .openPalm)] }
        XCTAssertEqual(
            count(s.events) {
                if case .gesture(.palmHold, _) = $0 { return true }; return false
            }, 1)
    }

    func testTwoHandZoomEmitsStepsAndNoClicks() {
        let s = Script()
        func pair(_ gap: Double) -> [HandPose] {
            [
                SyntheticHands.hand(at: Point2(0.5 - gap / 2, 0.5), pose: .point(pinchRatio: 0.1), chirality: .left),
                SyntheticHands.hand(at: Point2(0.5 + gap / 2, 0.5), pose: .point(pinchRatio: 0.1), chirality: .right),
            ]
        }
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 30) { i in pair(0.3 + Double(i) * 0.01) }  // spread 0.3 → 0.6
        XCTAssertEqual(s.engine.state, .zooming)
        s.run(frames: 5) { _ in
            [SyntheticHands.hand(at: Point2(0.8, 0.5), pose: .point(pinchRatio: 0.8), chirality: .right)]
        }
        let zoomIn = count(s.events) {
            if case .zoom(let n) = $0 { return n > 0 }; return false
        }
        XCTAssertGreaterThanOrEqual(zoomIn, 2)
        XCTAssertEqual(
            count(s.events) {
                if case .zoom(let n) = $0 { return n < 0 }; return false
            }, 0)
        XCTAssertEqual(s.clicks, 0, "releasing after a zoom must not click")
        XCTAssertEqual(s.rightClicks, 0)
    }

    func testDragDisabledNeverPressesButton() {
        var config = GestureConfig()
        config.dragEnabled = false
        let s = Script(config: config)
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.8))] }
        s.run(frames: 4) { _ in [SyntheticHands.hand(at: self.p, pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 30) { i in [SyntheticHands.hand(at: Point2(0.5 + Double(i) * 0.006, 0.5), pose: .point(pinchRatio: 0.1))] }
        s.run(frames: 5) { _ in [SyntheticHands.hand(at: Point2(0.68, 0.5), pose: .point(pinchRatio: 0.8))] }
        XCTAssertEqual(s.touchDowns, 0)
        XCTAssertEqual(s.clicks, 0)
    }

    func testFistCanBeABindableGesture() {
        var config = GestureConfig()
        config.fistTogglesPause = false
        let s = Script(config: config)
        s.run(frames: 75) { _ in [SyntheticHands.hand(at: self.p, pose: .fist)] }
        XCTAssertFalse(s.engine.isPaused)
        XCTAssertEqual(
            count(s.events) {
                if case .gesture(.fistHold, _) = $0 { return true }; return false
            }, 1)
    }
}

final class BindingsAndRouterTests: XCTestCase {
    let identity: (Point2) -> Point2 = { $0 }

    func testTouchPresetFlags() {
        var config = GestureConfig()
        BindingPreset.touch.bindingSet.apply(to: &config)
        XCTAssertFalse(config.swipesEnabled)
        XCTAssertFalse(config.palmHoldEnabled)
        XCTAssertTrue(config.fistTogglesPause)
        XCTAssertTrue(config.dragEnabled && config.scrollEnabled && config.zoomEnabled)
    }

    func testMediaPresetEnablesSwipesAndPalm() {
        var config = GestureConfig()
        BindingPreset.media.bindingSet.apply(to: &config)
        XCTAssertTrue(config.swipesEnabled)
        XCTAssertTrue(config.palmHoldEnabled)
    }

    func testRouterMapsTapToPointerClickAtMappedPoint() {
        let router = CommandRouter(bindings: BindingPreset.touch.bindingSet)
        let out = router.commands(for: .click(Point2(0.25, 0.75))) { Point2($0.x * 2, $0.y) }
        XCTAssertEqual(out, [.pointerClick(Point2(0.5, 0.75), button: .left, count: 1)])
        XCTAssertEqual(
            router.commands(for: .rightClick(Point2(0.1, 0.1)), map: identity),
            [.pointerClick(Point2(0.1, 0.1), button: .right, count: 1)])
    }

    func testRouterUsesBindingsForSwipesAndZoom() {
        let media = CommandRouter(bindings: BindingPreset.media.bindingSet)
        XCTAssertEqual(media.commands(for: .gesture(.swipeLeft, .zero), map: identity), [.system(.nextTrack)])
        XCTAssertEqual(media.commands(for: .zoom(steps: 2), map: identity), [.system(.zoomIn), .system(.zoomIn)])
        let touch = CommandRouter(bindings: BindingPreset.touch.bindingSet)
        XCTAssertEqual(touch.commands(for: .gesture(.swipeLeft, .zero), map: identity), [])
        XCTAssertEqual(touch.commands(for: .clutch(paused: true), map: identity), [.pauseChanged(true)])
    }

    func testPerAppOverridesAndCustomPreset() {
        var bindings = GestureBindings()
        bindings.bind(.swipeLeft, to: .keyShortcut(.rightArrow), forApp: "com.apple.Keynote")
        XCTAssertEqual(bindings.preset, .touch, "an app override doesn't change the base preset")
        XCTAssertEqual(bindings.set(for: "com.apple.Keynote").command(for: .swipeLeft), .keyShortcut(.rightArrow))
        XCTAssertEqual(bindings.set(for: "com.apple.Safari").command(for: .swipeLeft), .none)
        bindings.bind(.palmHold, to: .app(.listen))
        XCTAssertEqual(bindings.preset, .custom)
        bindings.choose(.touch)
        XCTAssertEqual(bindings.base, BindingPreset.touch.bindingSet)
    }

    func testBindingsRoundTripAsReadableJSON() throws {
        var bindings = GestureBindings(preset: .presenter)
        bindings.bind(.palmHold, to: .openApp("Safari"), forApp: "com.apple.Keynote")
        let data = try JSONEncoder().encode(bindings)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"pinchTap\""), "trigger keys should be readable strings")
        XCTAssertEqual(try JSONDecoder().decode(GestureBindings.self, from: data), bindings)
    }

    func testSensitivityPresets() {
        var precise = GestureConfig()
        Sensitivity.precise.apply(to: &precise)
        var relaxed = GestureConfig()
        Sensitivity.relaxed.apply(to: &relaxed)
        XCTAssertLessThan(precise.pinchEnter, relaxed.pinchEnter)
        XCTAssertLessThan(precise.filterMinCutoff, GestureConfig().filterMinCutoff)
        var balanced = GestureConfig()
        Sensitivity.balanced.apply(to: &balanced)
        XCTAssertEqual(balanced, GestureConfig())
    }

    func testRiskyCommands() {
        XCTAssertTrue(Command.typeText("hi").isRisky)
        XCTAssertTrue(Command.keyShortcut(KeyCombo(keyCode: 0x0C, keyLabel: "Q", command: true)).isRisky)
        XCTAssertFalse(Command.system(.playPause).isRisky)
        XCTAssertFalse(Command.click(button: .left, count: 1).isRisky)
    }
}

final class DeviceAndOutputTests: XCTestCase {
    func display(_ uuid: String, _ rect: CGRect, main: Bool = false) -> DisplayProfile {
        DisplayProfile(id: 1, uuid: uuid, name: uuid, bounds: rect, scale: 2, topInset: 0, refreshRate: 120, isBuiltin: main, isMain: main)
    }

    func testGlobalPointMapsAndClamps() {
        let d = display("A", CGRect(x: 1512, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(d.globalPoint(Point2(0, 0)), CGPoint(x: 1512, y: 0))
        XCTAssertEqual(d.globalPoint(Point2(0.5, 0.5)), CGPoint(x: 1512 + 960, y: 540))
        XCTAssertEqual(d.globalPoint(Point2(2, 2)), CGPoint(x: 1512 + 1919, y: 1079))
        XCTAssertEqual(d.normalized(CGPoint(x: 1512 + 960, y: 540)), Point2(0.5, 0.5))
    }

    func testDisplayTargetResolution() {
        let builtIn = display("A", CGRect(x: 0, y: 0, width: 1512, height: 982), main: true)
        let external = display("B", CGRect(x: 1512, y: 0, width: 1920, height: 1080))
        let all = [builtIn, external]
        XCTAssertEqual(DisplayTarget.main.resolve(in: all, cursor: nil)?.uuid, "A")
        XCTAssertEqual(DisplayTarget.underCursor.resolve(in: all, cursor: CGPoint(x: 2000, y: 10))?.uuid, "B")
        XCTAssertEqual(DisplayTarget.specific(uuid: "B").resolve(in: all, cursor: nil)?.uuid, "B")
        XCTAssertEqual(DisplayTarget.specific(uuid: "gone").resolve(in: all, cursor: nil)?.uuid, "A", "unplugged → main")
        XCTAssertNil(DisplayTarget.main.resolve(in: [], cursor: nil))
        XCTAssertEqual(calibrationKey(cameraID: "cam", displayUUID: "A"), "cam|A")
    }

    func testActiveDisplaysReadsThisMac() {
        let displays = DisplayProfile.activeDisplays()
        XCTAssertFalse(displays.isEmpty)
        XCTAssertEqual(displays.filter(\.isMain).count, 1)
        XCTAssertTrue(displays.allSatisfy { $0.bounds.width > 0 && $0.refreshRate > 0 && !$0.uuid.isEmpty })
    }

    func testSmootherConvergesAndPredicts() {
        var s = CursorSmoother()
        XCTAssertNil(s.position(at: 0))
        // Target moving right at 600 pt/s, updated at 30 Hz; display ticks at 120 Hz.
        var last = CGPoint.zero
        for frame in 0..<30 {
            let t = Double(frame) / 30
            s.setTarget(CGPoint(x: 600 * t, y: 100), at: t)
            for tick in 0..<4 { last = s.position(at: t + Double(tick) / 120)! }
        }
        let tEnd = 29.0 / 30 + 3.0 / 120
        XCTAssertEqual(last.y, 100, accuracy: 0.5)
        XCTAssertEqual(last.x, 600 * tEnd, accuracy: 25, "tracks a moving target closely")
        // Stationary target: settles exactly.
        s.setTarget(CGPoint(x: 300, y: 300), at: 2)
        s.setTarget(CGPoint(x: 300, y: 300), at: 2.05)
        var p = CGPoint.zero
        for tick in 0..<60 { p = s.position(at: 2.05 + Double(tick) / 120)! }
        XCTAssertEqual(p.x, 300, accuracy: 0.5)
        XCTAssertEqual(p.y, 300, accuracy: 0.5)
    }

    func testSmootherSnapsOnBigJumps() {
        var s = CursorSmoother()
        s.setTarget(CGPoint(x: 0, y: 0), at: 0)
        _ = s.position(at: 0)
        s.setTarget(CGPoint(x: 1500, y: 0), at: 0.03)
        XCTAssertEqual(s.position(at: 0.035)!.x, 1500, accuracy: 1)
    }

    final class MockHost: CommandHost {
        var log: [String] = []
        func perform(system action: SystemAction) -> Bool {
            log.append("system:\(action.rawValue)")
            return action == .playPause
        }
        func openApp(_ name: String) -> Bool { log.append("open:\(name)"); return true }
        func openURL(_ url: String) -> Bool { log.append("url:\(url)"); return true }
        func runShortcut(_ name: String) { log.append("shortcut:\(name)") }
        func perform(app action: AppAction) { log.append("app:\(action.rawValue)") }
        func speak(_ text: String) { log.append("speak:\(text)") }
        func pauseChanged(_ paused: Bool) { log.append("paused:\(paused)") }
    }

    func testExecutorRoutesToHostAndRateLimitsClicks() {
        let executor = CommandExecutor()
        executor.injector.enabled = false  // never move the real pointer in tests
        let host = MockHost()
        executor.host = host
        XCTAssertTrue(executor.execute(.openApp("Safari")))
        XCTAssertTrue(executor.execute(.system(.playPause)))
        XCTAssertTrue(executor.execute(.system(.missionControl)), "falls back to its keyboard shortcut")
        XCTAssertFalse(executor.execute(.system(.volumeUp)), "no host handling and no shortcut")
        executor.execute(.app(.listen))
        executor.execute(.pauseChanged(true))
        XCTAssertEqual(
            host.log,
            ["open:Safari", "system:playPause", "system:missionControl", "system:volumeUp", "app:listen", "paused:true"])

        let accepted = (0..<20).filter { _ in executor.execute(.pointerClick(Point2(0.5, 0.5), button: .left, count: 1), at: 10) }
        XCTAssertEqual(accepted.count, executor.maxClicksPerSecond)
        XCTAssertTrue(executor.execute(.pointerClick(Point2(0.5, 0.5), button: .left, count: 1), at: 11.5), "limit resets")
    }
}

final class FrameSchedulerTests: XCTestCase {
    func testStrides() {
        typealias S = FrameScheduler
        XCTAssertEqual(S.stride(handVisible: true, idleFor: 0, paused: false, thermal: .nominal, lowPower: false, cameraFPS: 30), 1)
        XCTAssertEqual(S.stride(handVisible: false, idleFor: 1, paused: false, thermal: .nominal, lowPower: false, cameraFPS: 30), 1)
        XCTAssertEqual(S.stride(handVisible: false, idleFor: 5, paused: false, thermal: .nominal, lowPower: false, cameraFPS: 30), 3)
        XCTAssertEqual(S.stride(handVisible: true, idleFor: 0, paused: true, thermal: .nominal, lowPower: false, cameraFPS: 30), 6)
        XCTAssertEqual(S.stride(handVisible: true, idleFor: 0, paused: false, thermal: .serious, lowPower: false, cameraFPS: 30), 2)
        XCTAssertEqual(S.stride(handVisible: true, idleFor: 0, paused: false, thermal: .nominal, lowPower: true, cameraFPS: 30), 2)
        XCTAssertEqual(S.stride(handVisible: true, idleFor: 0, paused: false, thermal: .critical, lowPower: false, cameraFPS: 30), 4)
    }

    func testShouldProcessHonoursStride() {
        var s = FrameScheduler()
        let processed = (0..<30).filter { _ in s.shouldProcess(stride: 3) }.count
        XCTAssertEqual(processed, 10)
        var every = FrameScheduler()
        XCTAssertEqual((0..<10).filter { _ in every.shouldProcess(stride: 1) }.count, 10)
    }
}

final class URLCommandTests: XCTestCase {
    func testSafeCommandsParse() {
        XCTAssertEqual(URLCommand.parse(URL(string: "fyngarin://pause")!), .app(.pause))
        XCTAssertEqual(URLCommand.parse(URL(string: "fyngarin://toggle")!), .app(.togglePause))
        XCTAssertEqual(URLCommand.parse(URL(string: "fyngarin://system/playPause")!), .system(.playPause))
        XCTAssertEqual(URLCommand.parse(URL(string: "FYNGARIN://Settings")!), .app(.showSettings))
    }

    func testUnsafeOrUnknownCommandsAreRefused() {
        for s in [
            "fyngarin://type?text=rm", "fyngarin://click", "fyngarin://open?app=Terminal", "fyngarin://system/nope", "https://pause",
            "fyngarin://listen",  // a web page must not be able to open the microphone
        ] {
            XCTAssertNil(URLCommand.parse(URL(string: s)!), s)
        }
    }

    func testOnlyAppNamesFromVoiceAndAssistant() {
        XCTAssertTrue(Command.isAppName("Visual Studio Code"))
        XCTAssertTrue(Command.isAppName("com.apple.Safari"))
        for bad in ["/tmp/x.app", "~/Downloads/evil.app", "file:///tmp/x.app", " "] { XCTAssertFalse(Command.isAppName(bad), bad) }
        XCTAssertNil(
            VoiceGrammar.parse("open /tmp/evil.app")?.commands.first { if case .openApp = $0 { return true } else { return false } })
    }
}
