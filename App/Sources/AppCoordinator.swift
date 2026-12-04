import AVFoundation
import AppKit
import CoreImage
import FyngarinCore
import QuartzCore
import ServiceManagement

/// Wires camera → pipeline → router → executor, drives the pointer at the display's refresh
/// rate, and owns all windows. Frames are processed on the camera queue; UI work hops to main.
final class AppCoordinator: NSObject, NSApplicationDelegate {
    let model = AppModel(settings: AppSettings.load())
    let camera = CameraManager()
    let pipeline = TrackingPipeline()
    let executor = CommandExecutor()
    let recorder = SessionRecorder()
    let clipRecorder = ClipRecorder()
    private let edgeLightController = EdgeLightController()
    private let activity = InputActivityMonitor()
    private let system = SystemHost()
    private let hud = HUDPanel()
    private let edgeLight = EdgeLight()
    private(set) var menu: StatusMenu!
    private(set) var voice: VoiceController!
    let voiceStudio = VoiceStudioBridge()
    let updater = Updater()
    private var displayLink: CADisplayLink?
    private var trustTimer: Timer?
    private var displayTimer: Timer?
    private var restartAttempts = 0
    private var suspendReasons = Set<String>()
    private var windows = WindowSet()

    /// State shared with the capture queue (guarded by `lock`).
    private struct Shared {
        var mapper = ScreenMapper()
        var router = CommandRouter(bindings: BindingPreset.touch.bindingSet)
        var calibrating = false
        var trusted = false
        var debugVisible = false
        var yieldToInput = true
        var lastProcessed = 0.0
    }
    private let lock = NSLock()
    private var shared = Shared()
    private func withShared<T>(_ body: (inout Shared) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&shared)
    }

    // Capture-queue-only state.
    private let ciContext = CIContext()
    private var scheduler = FrameScheduler()
    private var frameTimes: [Double] = []
    private var analysedTimes: [Double] = []
    private var lastHandTime = 0.0
    private var lastDebugImage = 0.0
    private var wasBacklit = false

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.info("Fyngarin \(Bundle.main.shortVersion, privacy: .public) starting")
        executor.host = self
        menu = StatusMenu(coordinator: self)
        voice = VoiceController(coordinator: self)
        voiceStudio.onFallback = { [weak self] note in DispatchQueue.main.async { self?.voice.showNote(note) } }
        model.onSettingsChanged = { [weak self] old, new in self?.settingsChanged(from: old, to: new) }

        refreshDisplays()
        applySettings(model.settings)
        voiceStudio.apply(model.settings.voice)
        voice.apply(model.settings.voice)
        voiceStudio.warmUp()
        observeSystem()

        KillSwitch.register { [weak self] in self?.togglePause() }
        ListenHotKey.register { [weak self] in self?.startListening() }
        activity.start()
        updateTrust(prompt: false)
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.updateTrust(prompt: false) }
        displayTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.followDisplayUnderCursor() }

        camera.onFrame = { [weak self] buffer, pts, arrival in self?.handleFrame(buffer, pts: pts, arrival: arrival) }
        camera.onRuntimeError = { [weak self] error in self?.cameraFailed(error) }

        if model.settings.onboardingCompleted {
            requestCameraAndStart()
            updateTrust(prompt: true)
        } else {
            showOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        executor.injector.releaseAll()
        recorder.stop()
        camera.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let command = URLCommand.parse(url) else {
                Log.commands.notice("Ignored URL: \(url.absoluteString, privacy: .public)")
                continue
            }
            executor.execute(command)
        }
    }

    // MARK: - Camera

    func requestCameraAndStart() {
        CameraManager.requestAccess { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.cameraAuthorized = granted
                if granted {
                    self.startCamera()
                } else {
                    self.model.cameraError = "Camera access is off. Turn it on in System Settings ▸ Privacy & Security ▸ Camera."
                    self.menu.refreshIcon()
                }
            }
        }
    }

    func startCamera(fallback: Bool = false) {
        guard suspendReasons.isEmpty else { return }
        camera.preferredFrameRate = model.settings.frameRate
        do {
            try camera.start(cameraID: fallback ? nil : model.settings.cameraID)
            model.cameraError = nil
            restartAttempts = 0
        } catch {
            model.cameraError = error.localizedDescription
        }
        model.cameraProfile = camera.profile
        model.cameras = CameraManager.availableCameras()
        model.videoEffectWarnings = CameraManager.videoEffectWarnings()
        updateMapping()
        menu.refreshIcon()
    }

    private func cameraFailed(_ error: Error) {
        model.cameraError = "Camera stopped: \(error.localizedDescription)"
        executor.injector.releaseAll()
        menu.refreshIcon()
        restartAttempts += 1
        let delay = min(30, pow(2, Double(restartAttempts - 1)))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.startCamera(fallback: true) }
    }

    // MARK: - Settings

    private func settingsChanged(from old: AppSettings, to new: AppSettings) {
        applySettings(new)
        if old.cameraID != new.cameraID || old.frameRate != new.frameRate { startCamera() }
        if old.displayTarget != new.displayTarget { refreshDisplays() }
        if old.voice != new.voice {
            voiceStudio.apply(new.voice)
            voice.apply(new.voice)
            if new.voice.usesVoiceStudio && !old.voice.usesVoiceStudio { voiceStudio.warmUp() }
        }
    }

    /// Pushes settings into the pipeline (on the capture queue).
    private func applySettings(_ s: AppSettings) {
        let bundleID = model.frontmostBundleID
        let config = s.gestureConfig(forApp: bundleID)
        let router = CommandRouter(bindings: s.bindings.set(for: bundleID))
        camera.queue.async { [pipeline, executor, edgeLightController] in
            pipeline.mirror = s.mirror
            pipeline.enhancementEnabled = s.enhancement
            pipeline.adaptiveProfiles = s.adaptiveProfiles
            pipeline.engine.handPreference = s.hand
            pipeline.baseConfig = config
            executor.injector.invertScroll = s.invertScroll
            executor.pointer.smoothingEnabled = s.smoothPointer
            edgeLightController.mode = s.edgeLight
        }
        withShared {
            $0.router = router
            $0.yieldToInput = s.yieldToInput
        }
        updateMapping()
        if !s.showRing { hud.hide() }
        if s.edgeLight == .off { edgeLight.hide() }
        windows.debug?.mirror = s.mirror
    }

    /// Picks the calibration for the current camera + display.
    private func updateMapping() {
        let s = model.settings
        var mapper = ScreenMapper(activeZone: s.activeZone)
        if let camera = camera.profile?.id, let display = model.activeDisplay?.uuid {
            mapper.calibration = s.calibrations[calibrationKey(cameraID: camera, displayUUID: display)]
        }
        withShared { $0.mapper = mapper }
    }

    // MARK: - Displays

    func refreshDisplays() {
        let displays = DisplayManager.displays()
        model.displays = displays
        let target = model.settings.displayTarget.resolve(in: displays, cursor: EventInjector.currentPointer)
        setActiveDisplay(target)
    }

    private func followDisplayUnderCursor() {
        guard model.settings.displayTarget == .underCursor, !model.calibrating else { return }
        // Only switch while the hand isn't driving the pointer, so the pointer can't chase itself across screens.
        guard !model.handVisible else { return }
        let target = DisplayTarget.underCursor.resolve(in: model.displays, cursor: EventInjector.currentPointer)
        if target?.uuid != model.activeDisplay?.uuid { setActiveDisplay(target) }
    }

    private func setActiveDisplay(_ display: DisplayProfile?) {
        model.activeDisplay = display
        executor.display = display
        updateMapping()
        startDisplayLink(for: display)
        if edgeLight.isShown, let screen = DisplayManager.screen(for: display) { edgeLight.show(on: screen) }
        if let display { Log.devices.info("Target display: \(display.summary, privacy: .public)") }
    }

    private func startDisplayLink(for display: DisplayProfile?) {
        displayLink?.invalidate()
        guard let screen = DisplayManager.screen(for: display) ?? NSScreen.main else { return }
        let link = screen.displayLink(target: self, selector: #selector(displayTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Runs at the display's refresh rate (60 / 120 Hz).
    @objc private func displayTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let position = executor.pointer.tick(at: now) ?? executor.pointer.currentPosition
        let lastProcessed = withShared { $0.lastProcessed }

        // Watchdog: never leave a button held if frames stop arriving.
        if executor.injector.isLeftDown && now - lastProcessed > 0.25 {
            Log.output.notice("Watchdog released a held button (pipeline stalled)")
            executor.injector.releaseAll()
            executor.pointer.reset()
        }

        let snap = model.snapshot
        if model.settings.showRing, snap.screenCursor != nil, !model.calibrating, let position {
            hud.show(at: position, pinch: snap.pinchStrength, state: snap.state, hint: currentHint(for: snap.state))
        } else {
            hud.hide()
        }
    }

    private func currentHint(for state: InteractionState) -> String? {
        let s = model.settings
        guard s.showHints, s.hintTapsRemaining > 0 else { return nil }
        switch state {
        case .hovering: return "Pinch to click"
        case .pinchPending: return "Release to click · hold to right-click"
        case .dragging: return "Open your fingers to drop"
        case .scrolling: return "Scrolling with two fingers"
        case .zooming: return "Spread or pinch both hands to zoom"
        case .paused: return "Paused · hold a fist to resume"
        default: return nil
        }
    }

    // MARK: - Frame processing (capture queue)

    private func handleFrame(_ buffer: CVPixelBuffer, pts: Double, arrival now: Double) {
        clipRecorder.append(buffer, at: now)
        frameTimes.append(now)
        frameTimes.removeAll { now - $0 > 1 }

        let sh = withShared { $0 }
        let thermal = FrameScheduler.Thermal(rawValue: ProcessInfo.processInfo.thermalState.rawValue) ?? .nominal
        let stride = FrameScheduler.stride(
            handVisible: now - lastHandTime < 0.5, idleFor: now - lastHandTime, paused: pipeline.engine.isPaused && !sh.calibrating,
            thermal: thermal, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, cameraFPS: Double(max(1, frameTimes.count)))
        guard scheduler.shouldProcess(stride: stride) || sh.debugVisible else { return }
        analysedTimes.append(now)
        analysedTimes.removeAll { now - $0 > 1 }

        let suppressed = sh.yieldToInput && activity.shouldSuppress(now: now, lastInjection: executor.injector.lastPostTime)
        let result = pipeline.process(buffer, timestamp: now, suppressed: suppressed)
        if result.output.cursor != nil { lastHandTime = now }
        withShared { $0.lastProcessed = now }

        // While calibrating, the ring uses the uncalibrated mapping and taps are captured instead of clicked.
        let mapper = sh.calibrating ? ScreenMapper(activeZone: sh.mapper.activeZone) : sh.mapper
        var calibrationPoints: [Point2] = []
        var activities: [(ActivityEvent.Kind, String)] = []
        for event in result.output.events {
            if sh.calibrating {
                if case .click(let p) = event { calibrationPoints.append(p) }
                continue
            }
            if let note = Self.describe(event) { activities.append(note) }
            let commands = sh.router.commands(for: event, map: mapper.map)
            for command in commands {
                if case .pauseChanged = command {
                    executor.execute(command, at: now)
                } else if sh.trusted {
                    executor.execute(command, at: now)
                }
            }
        }

        let edgeOn = edgeLightController.update(meanLuma: result.luma.mean, state: result.lighting, timestamp: now)

        // Backlit: meter exposure on the hand instead of the bright window behind it.
        if result.lighting == .backlit, let c = result.output.cursor {
            camera.meterExposure(at: pipeline.mirror ? Point2(1 - c.x, c.y) : c)
            wasBacklit = true
        } else if wasBacklit {
            camera.meterExposure(at: nil)
            wasBacklit = false
        }

        if recorder.isRecording {
            recorder.append(
                HandFrame(
                    timestamp: now, hands: result.hands, lighting: result.lighting, meanLuma: result.luma.mean, suppressed: suppressed))
        }

        var image: CGImage?
        if sh.debugVisible && now - lastDebugImage > 1.0 / 15 {
            lastDebugImage = now
            let ci = CIImage(cvPixelBuffer: result.processedBuffer)
            image = ciContext.createCGImage(ci, from: ci.extent)
        }

        let latency = now - pts
        let snapshot = FrameSnapshot(
            screenCursor: result.output.cursor.map(mapper.map),
            pinchStrength: result.output.pinchStrength,
            state: result.output.state,
            lighting: result.lighting,
            meanLuma: result.luma.mean,
            enhanced: result.enhanced,
            edgeLightOn: edgeOn,
            fps: Double(frameTimes.count),
            analysedFPS: Double(analysedTimes.count),
            trackerMs: result.trackerMilliseconds,
            pipelineMs: result.totalMilliseconds,
            captureLatencyMs: latency > 0 && latency < 1 ? latency * 1000 : 0,
            hands: result.hands,
            image: image,
            paused: pipeline.engine.isPaused,
            calibrating: sh.calibrating
        )
        DispatchQueue.main.async { [weak self] in
            self?.apply(snapshot, calibrationPoints: calibrationPoints, activities: activities)
        }
    }

    private static func describe(_ event: GestureEvent) -> (ActivityEvent.Kind, String)? {
        switch event {
        case .click: return (.tap, "Pinch tap")
        case .rightClick: return (.rightClick, "Pinch hold")
        case .touchDown: return (.drag, "Drag started")
        case .touchUp: return (.drag, "Drag ended")
        case .scroll(_, _, .began): return (.scroll, "Two-finger scroll")
        case .zoom(let steps): return (.zoom, steps > 0 ? "Zoom in" : "Zoom out")
        case .gesture(let trigger, _):
            let kind: ActivityEvent.Kind = trigger.isSwipe ? .swipe : (trigger == .palmHold ? .palm : .fist)
            return (kind, trigger.label)
        case .clutch(let paused): return (.pause, paused ? "Paused (fist)" : "Resumed (fist)")
        default: return nil
        }
    }

    // MARK: - UI updates (main)

    private func apply(_ snapshot: FrameSnapshot, calibrationPoints: [Point2], activities: [(ActivityEvent.Kind, String)]) {
        var s = snapshot
        if s.image == nil { s.image = model.snapshot.image }
        model.snapshot = s
        for (kind, text) in activities {
            model.record(kind, text)
            if kind == .tap, model.settings.hintTapsRemaining > 0 { model.settings.hintTapsRemaining -= 1 }
        }
        if let debug = windows.debug, debug.isVisible {
            debug.update(s, cameraName: model.cameraProfile?.summary ?? "—", trackerName: pipeline.tracker.name)
        }
        calibrationPoints.forEach { windows.calibration?.capture($0) }
        if s.paused != model.paused {
            model.paused = s.paused
            menu.refreshIcon()
        }
        updateEdgeLight(on: s.edgeLightOn)
    }

    private func updateEdgeLight(on: Bool) {
        if on && !edgeLight.isShown, let screen = DisplayManager.screen(for: model.activeDisplay) ?? NSScreen.main {
            edgeLight.show(on: screen)
        } else if !on && edgeLight.isShown {
            edgeLight.hide()
        }
    }

    // MARK: - Pause, trust, system events

    func togglePause() { setPaused(!pipeline.engine.isPaused) }

    func setPaused(_ paused: Bool) {
        camera.queue.async { [weak self] in
            guard let self else { return }
            let events = self.pipeline.engine.setPaused(paused)
            let router = self.withShared { $0.router }
            for event in events {
                router.commands(for: event, map: { $0 }).forEach { self.executor.execute($0) }
            }
            self.executor.injector.releaseAll()
            DispatchQueue.main.async {
                self.model.paused = paused
                self.model.record(.pause, paused ? "Paused" : "Resumed")
                self.menu.refreshIcon()
            }
        }
    }

    func updateTrust(prompt: Bool) {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        let changed = withShared { s -> Bool in
            defer { s.trusted = trusted }
            return s.trusted != trusted
        }
        model.accessibilityTrusted = trusted
        if changed {
            menu.refreshIcon()
            // Global key monitors only work once Accessibility is granted; reinstall them.
            if trusted {
                activity.stop()
                activity.start()
            }
        }
    }

    private func observeSystem() {
        let center = NSWorkspace.shared.notificationCenter
        let pairs: [(Notification.Name, String, Bool)] = [
            (NSWorkspace.willSleepNotification, "sleep", true), (NSWorkspace.didWakeNotification, "sleep", false),
            (NSWorkspace.screensDidSleepNotification, "display sleep", true),
            (NSWorkspace.screensDidWakeNotification, "display sleep", false),
            (NSWorkspace.sessionDidResignActiveNotification, "user switched", true),
            (NSWorkspace.sessionDidBecomeActiveNotification, "user switched", false),
        ]
        for (name, reason, suspend) in pairs {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                suspend ? self?.suspend(reason) : self?.resume(reason)
            }
        }
        let distributed = DistributedNotificationCenter.default()
        let distributedPairs: [(String, String, Bool)] = [
            ("com.apple.screenIsLocked", "screen locked", true), ("com.apple.screenIsUnlocked", "screen locked", false),
            ("com.apple.screensaver.didstart", "screen saver", true), ("com.apple.screensaver.didstop", "screen saver", false),
        ]
        for (name, reason, suspend) in distributedPairs {
            distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                suspend ? self?.suspend(reason) : self?.resume(reason)
            }
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let self, app?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            self.model.frontmostAppName = app?.localizedName
            self.model.frontmostBundleID = app?.bundleIdentifier
            self.applySettings(self.model.settings)  // per-app bindings
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) {
            [weak self] _ in self?.refreshDisplays()
        }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) {
            [weak self] note in
            guard let self, let device = note.object as? AVCaptureDevice, device.uniqueID == self.camera.currentDevice?.uniqueID else {
                self?.model.cameras = CameraManager.availableCameras()
                return
            }
            self.startCamera(fallback: true)
        }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) {
            [weak self] _ in
            guard let self else { return }
            self.model.cameras = CameraManager.availableCameras()
            // The preferred camera (e.g. the iPhone) came back: switch to it.
            if let wanted = self.model.settings.cameraID, wanted != self.camera.currentDevice?.uniqueID,
                self.model.cameras.contains(where: { $0.id == wanted })
            {
                self.startCamera()
            }
        }
    }

    private func suspend(_ reason: String) {
        suspendReasons.insert(reason)
        model.suspendedReason = reason
        executor.injector.releaseAll()
        hud.hide()
        camera.stop()
        Log.app.info("Suspended: \(reason, privacy: .public)")
    }

    private func resume(_ reason: String) {
        suspendReasons.remove(reason)
        guard suspendReasons.isEmpty else { return }
        model.suspendedReason = nil
        if model.cameraAuthorized { startCamera() }
        Log.app.info("Resumed after \(reason, privacy: .public)")
    }

    // MARK: - Windows

    func startCalibration() {
        guard windows.calibration == nil else { return }
        let screen = DisplayManager.screen(for: model.activeDisplay) ?? NSScreen.main
        let controller = CalibrationController(screen: screen) { [weak self] homography in
            guard let self else { return }
            self.withShared { $0.calibrating = false }
            self.model.calibrating = false
            if let homography, let cameraID = self.camera.profile?.id, let display = self.model.activeDisplay?.uuid {
                self.model.settings.calibrations[calibrationKey(cameraID: cameraID, displayUUID: display)] = homography
                self.model.record(.other, "Calibrated")
            }
            self.windows.calibration = nil
        }
        windows.calibration = controller
        withShared { $0.calibrating = true }
        model.calibrating = true
        controller.start()
    }

    func resetCalibration() {
        guard let cameraID = camera.profile?.id, let display = model.activeDisplay?.uuid else { return }
        model.settings.calibrations[calibrationKey(cameraID: cameraID, displayUUID: display)] = nil
    }

    func showDebug() {
        if windows.debug == nil {
            let controller = DebugWindowController()
            controller.mirror = model.settings.mirror
            controller.onClose = { [weak self] in self?.withShared { $0.debugVisible = false } }
            windows.debug = controller
        }
        withShared { $0.debugVisible = true }
        windows.debug?.show()
    }

    func showTargetTest() {
        if windows.targetTest == nil { windows.targetTest = TargetTestController() }
        windows.targetTest?.show()
    }

    func showSettings(pane: SettingsPane? = nil) {
        if windows.settings == nil { windows.settings = SettingsWindowController(coordinator: self) }
        windows.settings?.show(pane: pane)
    }

    func showOnboarding() {
        if windows.onboarding == nil {
            windows.onboarding = OnboardingWindowController(coordinator: self) { [weak self] in
                self?.model.settings.onboardingCompleted = true
                self?.windows.onboarding = nil
            }
        }
        windows.onboarding?.show()
    }

    func toggleRecording() {
        if recorder.isRecording {
            recorder.stop()
        } else {
            _ = try? recorder.start()
        }
    }

    /// Records a raw camera test clip (explicit, opt-in; saved only on this Mac).
    func toggleClipRecording(label: String = "clip") {
        if clipRecorder.isRecording {
            Task { @MainActor in
                if let url = await clipRecorder.stop() {
                    model.record(.other, "Saved test clip")
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                model.objectWillChange.send()
            }
            return
        }
        guard let profile = camera.profile else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = ClipRecorder.defaultDirectory.appendingPathComponent("\(label)-\(stamp).mov")
        do {
            try clipRecorder.start(url: url, width: profile.width, height: profile.height)
            model.record(.other, "Recording test clip")
        } catch {
            model.cameraError = "Couldn't record a clip: \(error.localizedDescription)"
        }
        model.objectWillChange.send()
    }

    func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can also add Fyngarin in System Settings ▸ General ▸ Login Items."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        objectWillChangeLaunchAtLogin()
    }

    private func objectWillChangeLaunchAtLogin() { model.objectWillChange.send() }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }
}

/// Windows the coordinator owns.
private struct WindowSet {
    var debug: DebugWindowController?
    var calibration: CalibrationController?
    var targetTest: TargetTestController?
    var settings: SettingsWindowController?
    var onboarding: OnboardingWindowController?
}

// MARK: - CommandHost

extension AppCoordinator: CommandHost {
    func perform(system action: SystemAction) -> Bool {
        guard SystemHost.isMediaKey(action) else { return false }  // the executor sends its keyboard shortcut
        return onMain { self.system.mediaKey(action) }
    }

    func openApp(_ name: String) -> Bool { onMain { self.system.openApp(name) } }

    func openURL(_ url: String) -> Bool { onMain { self.system.openURL(url) } }

    func runShortcut(_ name: String) { DispatchQueue.main.async { self.system.runShortcut(name) } }

    func perform(app action: AppAction) {
        DispatchQueue.main.async {
            switch action {
            case .togglePause: self.togglePause()
            case .pause: self.setPaused(true)
            case .resume: self.setPaused(false)
            case .calibrate: self.startCalibration()
            case .showSettings: self.showSettings()
            case .listen: self.startListening()
            }
        }
    }

    func speak(_ text: String) { DispatchQueue.main.async { self.system.speak(text) } }

    /// Speaks a reply (voice assistant).
    /// Uses the chosen voice (VoiceStudio or macOS), falling back to macOS if VoiceStudio can't start speaking.
    func speakNow(_ text: String) {
        stopSpeaking()
        guard model.settings.voice.speechOutput == .voiceStudio else {
            system.speak(text)
            return
        }
        Task { [weak self] in
            guard let self, await self.voiceStudio.speak(text) == nil else { return }
            await MainActor.run { self.system.speak(text) }
        }
    }

    func stopSpeaking() {
        system.stopSpeaking()
        voiceStudio.stopSpeaking()
    }

    func pauseChanged(_ paused: Bool) {
        DispatchQueue.main.async {
            self.model.paused = paused
            self.menu.refreshIcon()
        }
    }

    /// Push-to-talk (⌃⌥Space or a gesture bound to "Listen").
    @objc func startListening() {
        voice.listen()
    }

    /// Runs AppKit work on main. From the camera queue it never blocks (a synchronous hop could
    /// deadlock with camera reconfiguration on main), so it reports success optimistically.
    private func onMain(_ body: @escaping () -> Bool) -> Bool {
        if Thread.isMainThread { return body() }
        DispatchQueue.main.async { _ = body() }
        return true
    }
}

extension Bundle {
    var shortVersion: String { (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?" }
}
