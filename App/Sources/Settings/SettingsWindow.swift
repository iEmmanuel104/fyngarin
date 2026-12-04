import AppKit
import FyngarinCore
import FyngarinVoice
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, gestures, camera, display, voice, privacy, advanced, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .gestures: return "Gestures"
        case .camera: return "Camera"
        case .display: return "Display"
        case .voice: return "Voice & Assistant"
        case .privacy: return "Privacy"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .gestures: return "hand.point.up.left"
        case .camera: return "camera"
        case .display: return "display"
        case .voice: return "waveform"
        case .privacy: return "hand.raised"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let selection: SettingsSelection

    init(coordinator: AppCoordinator) {
        selection = SettingsSelection()
        let root = SettingsView(coordinator: coordinator, model: coordinator.model, selection: selection)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()
        window.title = "Fyngarin Settings"
        window.contentView = NSHostingView(rootView: root)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("FyngarinSettings")
        window.center()
        window.delegate = self
    }

    func show(pane: SettingsPane?) {
        if let pane { selection.pane = pane }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

final class SettingsSelection: ObservableObject {
    @Published var pane: SettingsPane = .general
}

struct SettingsView: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel
    @ObservedObject var selection: SettingsSelection

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: Binding(get: { selection.pane }, set: { selection.pane = $0 ?? .general })) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(selection.pane.title).font(.title2.bold())
                    pane
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
            }
        }
    }

    @ViewBuilder private var pane: some View {
        switch selection.pane {
        case .general: GeneralPane(coordinator: coordinator, model: model)
        case .gestures: GesturesPane(model: model)
        case .camera: CameraPane(coordinator: coordinator, model: model)
        case .display: DisplayPane(coordinator: coordinator, model: model)
        case .voice: VoicePane(coordinator: coordinator, model: model)
        case .privacy: PrivacyPane(coordinator: coordinator, model: model)
        case .advanced: AdvancedPane(coordinator: coordinator, model: model)
        case .about: AboutPane()
        }
    }
}

// MARK: - Shared pieces

struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
            if let footer { Text(footer).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct StatusRow: View {
    let ok: Bool
    let title: String
    let detail: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let actionTitle, let action, !ok { Button(actionTitle, action: action) }
        }
    }
}

// MARK: - General

struct GeneralPane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsSection(title: "Status") {
            StatusRow(
                ok: model.cameraAuthorized && model.cameraError == nil, title: "Camera",
                detail: model.cameraError ?? model.cameraProfile?.summary ?? "Waiting for the camera…", actionTitle: "Allow…"
            ) { coordinator.requestCameraAndStart() }
            StatusRow(
                ok: model.accessibilityTrusted, title: "Accessibility",
                detail: model.accessibilityTrusted ? "Fyngarin can move the pointer and click." : "Needed to move the pointer and click.",
                actionTitle: "Open Settings…"
            ) { coordinator.updateTrust(prompt: true) }
            StatusRow(
                ok: !model.paused, title: model.paused ? "Paused" : "Active",
                detail: "Hold a fist for 1 s or press \(KillSwitch.displayString) to pause or resume.", actionTitle: "Resume"
            ) { coordinator.setPaused(false) }
        }
        SettingsSection(title: "How it feels") {
            Picker("Sensitivity", selection: $model.settings.sensitivity) {
                ForEach(Sensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Hand", selection: $model.settings.hand) {
                Text("Right hand").tag(HandPreference.right)
                Text("Left hand").tag(HandPreference.left)
                Text("Either hand").tag(HandPreference.any)
            }
            Toggle("Show the touch ring around the pointer", isOn: $model.settings.showRing)
            Toggle("Show gesture hints while learning", isOn: $model.settings.showHints)
        }
        SettingsSection(title: "Startup") {
            Toggle(
                "Open Fyngarin at login",
                isOn: Binding(get: { coordinator.launchAtLogin }, set: { _ in coordinator.toggleLaunchAtLogin() }))
            Button("Run the setup guide again…") { coordinator.showOnboarding() }
        }
    }
}

// MARK: - Gestures

struct GesturesPane: View {
    @ObservedObject var model: AppModel
    @State private var scope: String = ""  // "" = all apps, else a bundle ID

    private var runningApps: [(name: String, id: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in app.bundleIdentifier.map { (app.localizedName ?? $0, $0) } }
            .sorted { $0.name < $1.name }
    }

    private func appName(_ id: String) -> String {
        runningApps.first(where: { $0.id == id })?.name ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
            .deletingPathExtension().lastPathComponent ?? id
    }

    private var currentSet: Binding<BindingSet> {
        Binding(
            get: {
                scope.isEmpty ? model.settings.bindings.base : (model.settings.bindings.appOverrides[scope] ?? model.settings.bindings.base)
            },
            set: { newValue in
                if scope.isEmpty {
                    model.settings.bindings.base = newValue
                    if newValue != model.settings.bindings.preset.bindingSet { model.settings.bindings.preset = .custom }
                } else {
                    model.settings.bindings.appOverrides[scope] = newValue
                }
            })
    }

    var body: some View {
        SettingsSection(title: "Preset", footer: model.settings.bindings.preset.summary) {
            Picker(
                "Gesture preset", selection: Binding(get: { model.settings.bindings.preset }, set: { model.settings.bindings.choose($0) })
            ) {
                ForEach(BindingPreset.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }

        SettingsSection(title: "Bindings", footer: "Per-app bindings apply while that app is in front.") {
            HStack {
                Picker("Apply to", selection: $scope) {
                    Text("All apps").tag("")
                    ForEach(Array(model.settings.bindings.appOverrides.keys).sorted(), id: \.self) { id in
                        Text(appName(id)).tag(id)
                    }
                }
                Menu("Add app…") {
                    ForEach(runningApps.filter { model.settings.bindings.appOverrides[$0.id] == nil }, id: \.id) { app in
                        Button(app.name) {
                            model.settings.bindings.appOverrides[app.id] = model.settings.bindings.base
                            scope = app.id
                        }
                    }
                }
                .fixedSize()
                if !scope.isEmpty {
                    Button("Remove") {
                        model.settings.bindings.appOverrides[scope] = nil
                        scope = ""
                    }
                }
            }
            Divider()
            ForEach(GestureTrigger.allCases, id: \.self) { trigger in
                HStack(alignment: .firstTextBaseline) {
                    Text(trigger.label).frame(width: 190, alignment: .leading)
                    CommandEditor(
                        command: Binding(
                            get: { currentSet.wrappedValue.command(for: trigger) },
                            set: { currentSet.wrappedValue.bindings[trigger] = $0 }))
                }
            }
            Divider()
            Toggle("Pinch & move drags", isOn: currentSet.dragEnabled)
            Toggle("Two fingers together scroll", isOn: currentSet.scrollEnabled)
            Toggle("Two hands pinch to zoom (⌘= / ⌘-)", isOn: currentSet.zoomEnabled)
        }

        SettingsSection(title: "Try it", footer: "Make a gesture in front of the camera; the last one recognized shows here.") {
            HStack {
                Image(systemName: "hand.wave").foregroundStyle(.secondary)
                Text(model.lastActivity.isEmpty ? "Waiting for a gesture…" : model.lastActivity).font(.title3.weight(.medium))
                Spacer()
                Text(model.snapshot.state.label).foregroundStyle(.secondary)
            }
        }
    }
}

/// Picks the command a gesture runs.
struct CommandEditor: View {
    @Binding var command: Command

    enum Kind: String, CaseIterable, Identifiable {
        case none, click, doubleClick, rightClick, system, fyngarin, key, openApp, openURL, shortcut, type
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "Nothing"
            case .click: return "Click"
            case .doubleClick: return "Double-click"
            case .rightClick: return "Right-click"
            case .system: return "System action"
            case .fyngarin: return "Fyngarin action"
            case .key: return "Keyboard shortcut"
            case .openApp: return "Open app"
            case .openURL: return "Open website"
            case .shortcut: return "Run Shortcut"
            case .type: return "Type text"
            }
        }
    }

    private var kind: Kind {
        switch command {
        case .none: return .none
        case .click(.right, _): return .rightClick
        case .click(_, let count): return count >= 2 ? .doubleClick : .click
        case .system: return .system
        case .app: return .fyngarin
        case .keyShortcut: return .key
        case .openApp: return .openApp
        case .openURL: return .openURL
        case .runShortcut: return .shortcut
        case .typeText: return .type
        default: return .none
        }
    }

    private func setKind(_ k: Kind) {
        guard k != kind else { return }
        switch k {
        case .none: command = .none
        case .click: command = .click(button: .left, count: 1)
        case .doubleClick: command = .click(button: .left, count: 2)
        case .rightClick: command = .click(button: .right, count: 1)
        case .system: command = .system(.playPause)
        case .fyngarin: command = .app(.togglePause)
        case .key: command = .keyShortcut(.space)
        case .openApp: command = .openApp("Safari")
        case .openURL: command = .openURL("https://")
        case .shortcut: command = .runShortcut("")
        case .type: command = .typeText("")
        }
    }

    private func text(_ make: @escaping (String) -> Command, _ current: String) -> Binding<String> {
        Binding(get: { current }, set: { command = make($0) })
    }

    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { kind }, set: setKind)) {
                ForEach(Kind.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .frame(width: 170)
            switch command {
            case .system(let action):
                Picker("", selection: Binding(get: { action }, set: { command = .system($0) })) {
                    ForEach(SystemAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
            case .app(let action):
                Picker("", selection: Binding(get: { action }, set: { command = .app($0) })) {
                    ForEach(AppAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
            case .keyShortcut(let combo):
                KeyRecorder(combo: Binding(get: { combo }, set: { command = .keyShortcut($0) }))
            case .openApp(let name):
                TextField("App name", text: text({ .openApp($0) }, name))
            case .openURL(let url):
                TextField("https://…", text: text({ .openURL($0) }, url))
            case .runShortcut(let name):
                TextField("Shortcut name", text: text({ .runShortcut($0) }, name))
            case .typeText(let value):
                TextField("Text to type", text: text({ .typeText($0) }, value))
            default:
                EmptyView()
            }
        }
    }
}

/// Click, then press a shortcut to record it.
struct KeyRecorder: View {
    @Binding var combo: KeyCombo
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press a shortcut…" : combo.display) {
            recording ? stop() : start()
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags
            combo = KeyCombo(
                keyCode: event.keyCode, keyLabel: Self.label(for: event), command: flags.contains(.command),
                option: flags.contains(.option),
                control: flags.contains(.control), shift: flags.contains(.shift))
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func label(for event: NSEvent) -> String {
        switch event.keyCode {
        case 0x7B: return "←"
        case 0x7C: return "→"
        case 0x7D: return "↓"
        case 0x7E: return "↑"
        case 0x31: return "Space"
        case 0x24: return "↩"
        case 0x35: return "Esc"
        case 0x30: return "⇥"
        case 0x33: return "⌫"
        case 0x74: return "Page Up"
        case 0x79: return "Page Down"
        default: return (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}

// MARK: - Camera

struct CameraPane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsSection(title: "Camera", footer: model.cameraProfile?.summary) {
            Picker(
                "Camera",
                selection: Binding(get: { model.settings.cameraID ?? model.cameraProfile?.id ?? "" }, set: { model.settings.cameraID = $0 })
            ) {
                ForEach(model.cameras, id: \.id) { Text("\($0.name) (\($0.kind))").tag($0.id) }
            }
            Picker("Frame rate", selection: $model.settings.frameRate) {
                Text("30 fps — balanced").tag(30.0)
                Text("60 fps — lowest latency").tag(60.0)
            }
            .pickerStyle(.segmented)
            Toggle("Mirror (move right → pointer moves right)", isOn: $model.settings.mirror)
            Button("Show what the camera sees…") { coordinator.showDebug() }
        }
        SettingsSection(
            title: "Light",
            footer:
                "Fyngarin brightens frames and loosens gestures automatically in poor light. An iPhone camera works far better in the dark."
        ) {
            HStack {
                Text("Now:")
                Text("\(model.snapshot.lighting.label) (luma \(Int(model.snapshot.meanLuma)))").foregroundStyle(.secondary)
            }
            Toggle("Brighten the image in low light", isOn: $model.settings.enhancement)
            Toggle("Adapt gesture thresholds to the light", isOn: $model.settings.adaptiveProfiles)
            Picker("Edge light", selection: $model.settings.edgeLight) {
                Text("Off").tag(EdgeLightController.Mode.off)
                Text("Auto in dark rooms").tag(EdgeLightController.Mode.auto)
                Text("Always on").tag(EdgeLightController.Mode.on)
            }
            Text("The edge light is a thin glow around the screen edges that lights your hand. It is off unless you choose it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if !model.videoEffectWarnings.isEmpty {
            SettingsSection(title: "Camera effects") {
                ForEach(model.videoEffectWarnings, id: \.self) { warning in
                    Label(warning.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Button("Open Video Effects…") { CameraManager.showVideoEffectsSettings() }
            }
        }
    }
}

// MARK: - Display

struct DisplayPane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel

    private var reach: Binding<Double> {
        Binding(
            get: { model.settings.activeZone.width },
            set: { w in
                let h = w  // square-ish reach area, centred slightly above the middle
                model.settings.activeZone = NormalizedRect(x: (1 - w) / 2, y: max(0, 0.42 - h / 2), width: w, height: h)
            })
    }

    var body: some View {
        SettingsSection(title: "Which display", footer: model.activeDisplay.map { "Controlling: \($0.summary)" }) {
            Picker("Control", selection: $model.settings.displayTarget) {
                Text("Main display").tag(DisplayTarget.main)
                Text("Display under the pointer").tag(DisplayTarget.underCursor)
                ForEach(model.displays, id: \.uuid) { Text($0.name).tag(DisplayTarget.specific(uuid: $0.uuid)) }
            }
            ForEach(model.displays, id: \.uuid) { display in
                Label(display.summary, systemImage: display.isBuiltin ? "laptopcomputer" : "display")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        SettingsSection(
            title: "Calibration",
            footer:
                "Calibration matches where you point to where the pointer goes, for this camera and display. Redo it if you move the camera."
        ) {
            StatusRow(
                ok: model.hasCalibration, title: model.hasCalibration ? "Calibrated" : "Not calibrated",
                detail: model.hasCalibration ? "Using your 4-point calibration." : "Using the default reach area below.")
            HStack {
                Button(model.hasCalibration ? "Recalibrate…" : "Calibrate…") { coordinator.startCalibration() }
                if model.hasCalibration { Button("Reset") { coordinator.resetCalibration() } }
            }
        }
        SettingsSection(title: "Pointer") {
            Toggle("Smooth the pointer at the display's refresh rate", isOn: $model.settings.smoothPointer)
            VStack(alignment: .leading) {
                Text("Reach area (when not calibrated): \(Int(reach.wrappedValue * 100))% of the camera view")
                Slider(value: reach, in: 0.35...0.9)
                Text("Smaller = less arm movement, larger = more precision.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Voice

struct VoicePane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel
    @State private var apiKey = ""
    @State private var hasKey = KeychainStore.read(KeychainStore.anthropicAccount) != nil
    @State private var testResult = ""
    @State private var testing = false

    var body: some View {
        SettingsSection(
            title: "Voice control",
            footer:
                "Press \(ListenHotKey.displayString) (or bind a gesture to “Listen”), say a command, then pause. Speech is recognized on your Mac."
        ) {
            Toggle("Enable voice commands", isOn: $model.settings.voice.enabled)
            Toggle("Listen for “Hey Jarvis” (uses more battery)", isOn: $model.settings.voice.wakeWord)
                .disabled(!model.settings.voice.enabled)
            Toggle("Speak replies", isOn: $model.settings.voice.speakReplies)
                .disabled(!model.settings.voice.enabled)
            StatusRow(
                ok: VoiceController.microphoneAuthorized, title: "Microphone",
                detail: VoiceController.microphoneAuthorized ? "Allowed." : "You'll be asked the first time you talk to Fyngarin.")
            Text("Try: “open Safari”, “scroll down”, “new tab”, “next song”, “type hello”, “mission control”, “pause tracking”.")
                .font(.callout).foregroundStyle(.secondary)
        }
        VoiceStudioSection(coordinator: coordinator, model: model)
        SettingsSection(
            title: "Assistant",
            footer: "Commands Fyngarin doesn't know go to the assistant, which acts through the same commands as your gestures."
        ) {
            Picker("Model", selection: $model.settings.voice.provider) {
                ForEach(VoiceSettings.Provider.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if model.settings.voice.provider == .claude {
                HStack {
                    SecureField(hasKey ? "API key saved in Keychain" : "Anthropic API key (sk-ant-…)", text: $apiKey)
                    Button("Save") {
                        if KeychainStore.write(
                            apiKey.trimmingCharacters(in: .whitespacesAndNewlines), account: KeychainStore.anthropicAccount)
                        {
                            hasKey = true
                            apiKey = ""
                        }
                    }
                    .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    if hasKey {
                        Button("Remove") {
                            KeychainStore.delete(KeychainStore.anthropicAccount)
                            hasKey = false
                        }
                    }
                }
                Text("Uses Claude Opus 5.5 with your own key. Only the text of your request is sent to Anthropic.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            StatusRow(ok: coordinator.voice.assistantStatus == "Ready", title: "Assistant", detail: coordinator.voice.assistantStatus)
            Toggle("Ask before risky actions (typing, closing windows, running shortcuts)", isOn: $model.settings.voice.confirmRisky)
        }
        SettingsSection(title: "Test") {
            HStack {
                Button("Talk now (\(ListenHotKey.displayString))") { coordinator.startListening() }
                    .disabled(!model.settings.voice.enabled)
                Button(testing ? "Testing…" : "Run speech self-test") {
                    testing = true
                    Task { @MainActor in
                        let result = await VoiceController.selfTest()
                        testing = false
                        if let error = result.error {
                            testResult = "Failed: \(error)"
                        } else {
                            testResult = "Heard “\(result.transcript)” → \(result.intent?.reply ?? "no command")"
                        }
                    }
                }
                .disabled(testing)
            }
            if !testResult.isEmpty { Text(testResult).font(.callout) }
        }
    }
}

// MARK: - VoiceStudio

/// Optional natural voices and Whisper-class recognition from a separately installed VoiceStudio app.
struct VoiceStudioSection: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel
    @State private var status: VoiceStudioBridge.Status = .notRunning
    @State private var voices: [VoiceStudioVoice] = []
    @State private var testing = false
    @State private var note = ""
    @State private var remoteKey = ""
    @State private var hasRemoteKey = KeychainStore.read(VoiceStudioClient.keychainAccount) != nil
    @State private var showAdvanced = false

    var body: some View {
        SettingsSection(
            title: "VoiceStudio (optional)",
            footer:
                "VoiceStudio is a separate open-source app (AGPL-3.0) that runs voice models on your Mac. Fyngarin talks to it over a local connection; nothing leaves this Mac. If it isn't running, Fyngarin uses Apple's speech."
        ) {
            StatusRow(ok: status.isRunning, title: "VoiceStudio", detail: statusDetail)
            HStack {
                switch status {
                case .notInstalled:
                    Button("Get VoiceStudio") { NSWorkspace.shared.open(VoiceStudioBridge.downloadURL) }
                    Button("Copy Homebrew command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(VoiceStudioBridge.installCommand, forType: .string)
                        note = "Copied. Paste it into Terminal."
                    }
                case .notRunning:
                    Button("Start VoiceStudio") {
                        coordinator.voiceStudio.launch()
                        status = .starting
                        Task { @MainActor in
                            _ = await coordinator.voiceStudio.waitUntilRunning(timeout: 60)
                            await refresh()
                        }
                    }
                case .starting:
                    ProgressView().controlSize(.small)
                case .running:
                    if let app = VoiceStudioBridge.appURL {
                        Button("Open VoiceStudio") { NSWorkspace.shared.open(app) }
                    }
                }
                Button("Check again") { Task { @MainActor in await refresh() } }
            }
            Picker("Speak replies with", selection: $model.settings.voice.speechOutput) {
                ForEach(VoiceSettings.SpeechOutput.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if model.settings.voice.speechOutput == .voiceStudio {
                HStack {
                    Picker("Voice", selection: $model.settings.voice.voiceStudioVoice) {
                        Text("VoiceStudio default").tag(String?.none)
                        ForEach(voices.filter(\.isProfile)) { Text($0.name).tag(Optional($0.id)) }
                        if let current = model.settings.voice.voiceStudioVoice, !voices.contains(where: { $0.id == current }) {
                            Text(current).tag(Optional(current))
                        }
                    }
                    Button(testing ? "Speaking…" : "Test voice") { testVoice() }
                        .disabled(testing || !status.isRunning)
                }
            }
            Picker("Recognize speech with", selection: $model.settings.voice.recognizer) {
                ForEach(VoiceSettings.Recognizer.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if model.settings.voice.recognizer == .voiceStudio {
                Text(
                    "Used for push-to-talk; needs a speech-to-text model installed in VoiceStudio (e.g. Whisper large-v3 MLX). If VoiceStudio fails, the same audio is recognized by Apple. “Hey Jarvis” always uses Apple's recognizer to save battery."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Start VoiceStudio in the background when needed", isOn: $model.settings.voice.launchVoiceStudio)
            DisclosureGroup("Remote VoiceStudio", isExpanded: $showAdvanced) {
                TextField("Address", text: $model.settings.voice.voiceStudioURL)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    SecureField(hasRemoteKey ? "API key saved in Keychain" : "API key (OMNIVOICE_API_KEY)", text: $remoteKey)
                    Button("Save") {
                        let key = remoteKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        if KeychainStore.write(key, account: VoiceStudioClient.keychainAccount) {
                            hasRemoteKey = true
                            remoteKey = ""
                            coordinator.voiceStudio.reloadKey()
                        }
                    }
                    .disabled(remoteKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    if hasRemoteKey {
                        Button("Remove") {
                            KeychainStore.delete(VoiceStudioClient.keychainAccount)
                            hasRemoteKey = false
                            coordinator.voiceStudio.reloadKey()
                        }
                    }
                }
                Text("Only needed for VoiceStudio on another computer. The key is sent only over https.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !note.isEmpty { Text(note).font(.callout) }
        }
        .task { await refresh() }
    }

    private var statusDetail: String {
        switch status {
        case .notInstalled: return "Not installed. Optional: adds natural voices and Whisper-class recognition."
        case .notRunning: return "Installed, not running."
        case .starting: return "Starting… the first launch can take a few minutes while it sets up."
        case .running(let info): return status.label + (info.features.isEmpty ? "" : ", local API ready.")
        }
    }

    @MainActor private func refresh() async {
        status = await coordinator.voiceStudio.status()
        if status.isRunning {
            voices = (try? await coordinator.voiceStudio.client.voices()) ?? []
        }
    }

    private func testVoice() {
        testing = true
        note = ""
        Task { @MainActor in
            let latency = await coordinator.voiceStudio.speak("Hi, I'm Fyngarin. This is how I'll sound.")
            testing = false
            note =
                latency.map { String(format: "Played. First audio after %.1f s.", $0) }
                ?? (coordinator.voiceStudio.lastError.map {
                    $0.needsSetupInVoiceStudio
                        ? "VoiceStudio needs a one-time setup: \($0.localizedDescription) Open VoiceStudio ▸ Model Catalogue."
                        : "VoiceStudio couldn't speak: \($0.localizedDescription)"
                } ?? "VoiceStudio couldn't speak.")
        }
    }
}

// MARK: - Privacy

struct PrivacyPane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel
    @State private var recording = false

    var body: some View {
        SettingsSection(title: "What stays on your Mac") {
            Label("Camera frames are analysed in memory and discarded. Nothing is saved or uploaded.", systemImage: "camera")
            Label("Speech is recognized on your Mac. Audio is never stored.", systemImage: "mic")
            Label(
                "If you use VoiceStudio, Fyngarin talks to it on this Mac only (unless you set a remote address).",
                systemImage: "waveform")
            Label("No analytics, no accounts, no servers.", systemImage: "lock")
            Label(
                "Claude is only used if you choose it and enter your own key; then only the text of your request is sent.",
                systemImage: "sparkles")
        }
        SettingsSection(
            title: "Session recordings",
            footer: "Recordings hold hand-landmark numbers only (no images). They help tune gestures and report bugs."
        ) {
            Toggle(
                "Record hand landmarks",
                isOn: Binding(
                    get: { coordinator.recorder.isRecording },
                    set: { _ in
                        coordinator.toggleRecording(); recording.toggle()
                    }))
            HStack {
                Button("Show in Finder") {
                    let dir = SessionRecorder.defaultDirectory
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                Button("Delete all recordings", role: .destructive) {
                    if coordinator.recorder.isRecording { coordinator.toggleRecording() }
                    try? FileManager.default.removeItem(at: SessionRecorder.defaultDirectory)
                }
            }
        }
    }
}

// MARK: - Advanced

struct AdvancedPane: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsSection(title: "Scrolling") {
            VStack(alignment: .leading) {
                Text(String(format: "Scroll speed: %.1f×", model.settings.scrollSpeed))
                Slider(value: $model.settings.scrollSpeed, in: 0.5...2.5, step: 0.25)
            }
            Toggle("Invert scroll direction", isOn: $model.settings.invertScroll)
        }
        SettingsSection(title: "Safety") {
            Toggle("Pause hand control while I type or use the trackpad", isOn: $model.settings.yieldToInput)
            Text("Emergency stop: \(KillSwitch.displayString) pauses or resumes instantly from anywhere.").font(.callout)
        }
        SettingsSection(
            title: "Test clips",
            footer:
                "Records raw camera video to ~/Library/Application Support/Fyngarin/clips for gesture regression tests. Nothing is uploaded; delete clips any time."
        ) {
            HStack {
                Button(coordinator.clipRecorder.isRecording ? "Stop recording clip" : "Record a test clip…") {
                    if coordinator.clipRecorder.isRecording {
                        coordinator.toggleClipRecording()
                        return
                    }
                    let alert = NSAlert()
                    alert.messageText = "Record camera video?"
                    alert.informativeText =
                        "Fyngarin will save what the camera sees until you stop. Use it to capture gestures for testing."
                    alert.addButton(withTitle: "Record")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn { coordinator.toggleClipRecording() }
                }
                Button("Show clips") {
                    try? FileManager.default.createDirectory(at: ClipRecorder.defaultDirectory, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([ClipRecorder.defaultDirectory])
                }
            }
        }
        SettingsSection(title: "Troubleshooting") {
            HStack {
                Button("Target test…") { coordinator.showTargetTest() }
                Button("Camera view…") { coordinator.showDebug() }
                Button("Export diagnostics…") { Diagnostics.export(model: model) }
            }
            HStack {
                Button("Show hints again") { model.settings.hintTapsRemaining = 8 }
                Button("Reset all settings…", role: .destructive) {
                    let alert = NSAlert()
                    alert.messageText = "Reset all Fyngarin settings?"
                    alert.informativeText = "Bindings, calibrations and preferences go back to their defaults."
                    alert.addButton(withTitle: "Reset")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn {
                        var fresh = AppSettings()
                        fresh.onboardingCompleted = true
                        model.settings = fresh
                    }
                }
            }
        }
    }
}

// MARK: - About

struct AboutPane: View {
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                Text("Fyngarin").font(.title.bold())
                Text("Version \(Bundle.main.shortVersion)").foregroundStyle(.secondary)
                Text("Use your Mac like a touchscreen with the camera. Free and open source (MIT).")
                Text("Hand tracking by Apple Vision. Made to stay on your Mac.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
