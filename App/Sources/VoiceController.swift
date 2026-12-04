import AVFoundation
import AppKit
import FyngarinCore
import FyngarinVoice

/// Push-to-talk, wake word, local commands and the assistant.
/// Flow: listen → transcript → VoiceGrammar (instant, on-device) → otherwise the Assistant (tools → commands).
/// Main-thread confined; callbacks from audio threads hop to main before touching state.
final class VoiceController: @unchecked Sendable {
    private unowned let coordinator: AppCoordinator
    private var model: AppModel { coordinator.model }
    private let listener = SpeechListener()
    private var wake: WakeWordDetector?
    private let hud = VoiceHUD()
    private var assistant: Assistant?
    private var assistantKey: Assistant.Provider?
    private(set) var busy = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        listener.onPartial = { [weak self] text in DispatchQueue.main.async { self?.hud.show(.listening(text)) } }
        listener.onLevel = { [weak self] level in DispatchQueue.main.async { self?.hud.level = level } }
    }

    // MARK: Settings

    func apply(_ settings: VoiceSettings) {
        listener.voiceStudio = settings.recognizer == .voiceStudio ? coordinator.voiceStudio.client : nil
        let wantWake = settings.enabled && settings.wakeWord
        if wantWake && wake == nil {
            startWakeWord()
        } else if !wantWake, let wake {
            wake.stop()
            self.wake = nil
        }
    }

    private var provider: Assistant.Provider {
        switch model.settings.voice.provider {
        case .onDevice: return .onDevice
        case .claude: return .claude(apiKey: KeychainStore.read(KeychainStore.anthropicAccount) ?? "")
        }
    }

    var assistantStatus: String {
        Assistant.unavailableReason(for: provider) ?? "Ready"
    }

    // MARK: Permissions

    static var microphoneAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    private func ensureMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    // MARK: Listening

    /// Push-to-talk: starts listening, or ends the utterance if already listening.
    func listen() {
        guard model.settings.voice.enabled else {
            coordinator.showSettings(pane: .voice)
            return
        }
        if busy {
            listener.stop()
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard await ensureMicrophone() else {
                hud.show(.error("Microphone access is off. Allow it in System Settings ▸ Privacy & Security ▸ Microphone."))
                return
            }
            wake?.stop()  // free the microphone and avoid self-triggering
            coordinator.stopSpeaking()  // don't transcribe our own reply
            coordinator.voiceStudio.warmUp()
            hud.show(.listening(""))
            do {
                let text = try await listener.listen()
                await handle(text)
            } catch {
                hud.show(.error(error.localizedDescription))
            }
            if model.settings.voice.enabled && model.settings.voice.wakeWord { startWakeWord() }
        }
    }

    func cancel() {
        listener.cancel()
        hud.hide()
    }

    /// A short status line in the voice HUD (e.g. a fallback notice).
    func showNote(_ text: String) {
        hud.show(.reply(text))
    }

    private func startWakeWord() {
        let detector = WakeWordDetector()
        detector.onFollowUp = { [weak self] text in DispatchQueue.main.async { self?.hud.show(.listening(text)) } }
        wake = detector
        Task { @MainActor [weak self] in
            guard let self, await self.ensureMicrophone() else { return }
            do {
                try await detector.start { [weak self] followUp in
                    await self?.wakeHeard(followUp)
                }
                Log.voice.info("Wake word listening")
            } catch {
                self.hud.show(.error("Wake word unavailable: \(error.localizedDescription)"))
                self.wake = nil
            }
        }
    }

    @MainActor private func wakeHeard(_ followUp: String) async {
        busy = true
        defer { busy = false }
        if followUp.isEmpty {
            // "Hey Jarvis" alone: ask for the request.
            hud.show(.listening(""))
            NSSound(named: "Tink")?.play()
            let text = (try? await listener.listen()) ?? ""
            await handle(text)
        } else {
            await handle(followUp)
        }
    }

    // MARK: Understanding and acting

    @MainActor func handle(_ transcript: String) async {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            hud.hide()
            return
        }
        model.record(.voice, "“\(text)”")
        if let intent = VoiceGrammar.parse(text) {
            var results: [String] = []
            for command in intent.commands { results.append(await perform(command)) }
            reply(results.first(where: { $0.hasPrefix("Cancelled") || $0.hasPrefix("I couldn't") }) ?? intent.reply)
            return
        }
        hud.show(.thinking(text))
        if let reason = Assistant.unavailableReason(for: provider) {
            reply("I didn't catch a command I know. \(reason)")
            return
        }
        if assistant == nil || assistantKey != provider {
            assistant = Assistant(provider: provider) { [weak self] command in
                guard let self else { return "Unavailable" }
                return await self.perform(command)
            }
            assistantKey = provider
        }
        do {
            let answer = try await assistant?.respond(to: text) ?? ""
            reply(answer.isEmpty ? "Done." : answer)
        } catch {
            Log.agent.error("Assistant failed: \(error.localizedDescription, privacy: .public)")
            reply("Sorry, the assistant couldn't do that: \(error.localizedDescription)")
        }
    }

    /// Executes a command for voice or the assistant, asking first when it's risky.
    @MainActor func perform(_ command: Command) async -> String {
        if command.isRisky && model.settings.voice.confirmRisky && !confirm(command) {
            return "Cancelled: \(command.label)"
        }
        if case .typeText = command, EventInjector.isSecureInputActive {
            return "I couldn't type: a password field is active."
        }
        if !model.accessibilityTrusted, Self.needsAccessibility(command) {
            return "I couldn't do that: Fyngarin needs Accessibility permission."
        }
        let ok = coordinator.executor.execute(command)
        model.record(.voice, command.label)
        return ok ? "Done: \(command.label)" : "I couldn't do that: \(command.label)"
    }

    private static func needsAccessibility(_ command: Command) -> Bool {
        switch command {
        case .openApp, .openURL, .app, .speak, .runShortcut, .none: return false
        case .system(let action): return action.keyCombo != nil
        default: return true
        }
    }

    @MainActor private func confirm(_ command: Command) -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(command.label)?"
        alert.informativeText = "Fyngarin's assistant wants to do this. Allow it?"
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        let front = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let ok = alert.runModal() == .alertFirstButtonReturn
        front?.activate()  // give focus back so typing lands in the right app
        return ok
    }

    @MainActor private func reply(_ text: String) {
        hud.show(.reply(text))
        if model.settings.voice.speakReplies { coordinator.speakNow(text) }
    }

    // MARK: Self-test

    /// Synthesises speech to a file, transcribes it and parses it (no microphone needed).
    static func selfTest() async -> (transcript: String, intent: VoiceIntent?, error: String?) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fyngarin-voicetest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("phrase.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "Hey Jarvis, open Safari"]
        do {
            try say.run()
            say.waitUntilExit()
            let transcript = try await SpeechListener(locale: Locale(identifier: "en-US")).transcribe(fileURL: file)
            let followUp = WakePhrase.match(in: transcript) ?? transcript
            return (transcript, VoiceGrammar.parse(followUp), nil)
        } catch {
            return ("", nil, error.localizedDescription)
        }
    }
}

/// A small panel under the menu bar showing what Fyngarin heard and did.
final class VoiceHUD {
    enum Content {
        case listening(String)
        case thinking(String)
        case reply(String)
        case error(String)
    }

    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let meter = NSLevelIndicator()
    private var hideWork: DispatchWorkItem?

    var level: Float = 0 {
        didSet { meter.doubleValue = Double(level) * 10 }
    }

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 56), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.sharingType = .none
        panel.hidesOnDeactivate = false

        let background = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.autoresizingMask = [.width, .height]
        panel.contentView = background

        icon.frame = NSRect(x: 14, y: 16, width: 24, height: 24)
        label.frame = NSRect(x: 48, y: 10, width: 330, height: 36)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.lineBreakMode = .byTruncatingHead
        label.maximumNumberOfLines = 2
        meter.frame = NSRect(x: 388, y: 22, width: 56, height: 12)
        meter.levelIndicatorStyle = .continuousCapacity
        meter.maxValue = 10
        [icon, label, meter].forEach(background.addSubview)
    }

    func show(_ content: Content) {
        hideWork?.cancel()
        let symbol: String
        let text: String
        var autoHide: TimeInterval?
        switch content {
        case .listening(let s):
            symbol = "waveform"
            text = s.isEmpty ? "Listening… (\(ListenHotKey.displayString) to stop)" : s
            meter.isHidden = false
        case .thinking(let s):
            symbol = "sparkles"
            text = "“\(s)”"
            meter.isHidden = true
        case .reply(let s):
            symbol = "checkmark.bubble"
            text = s
            meter.isHidden = true
            autoHide = 3
        case .error(let s):
            symbol = "exclamationmark.bubble"
            text = s
            meter.isHidden = true
            autoHide = 5
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
        label.stringValue = text
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - panel.frame.height - 12))
        }
        panel.orderFrontRegardless()
        if let autoHide {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + autoHide, execute: work)
        }
    }

    func hide() {
        hideWork?.cancel()
        panel.orderOut(nil)
    }
}
