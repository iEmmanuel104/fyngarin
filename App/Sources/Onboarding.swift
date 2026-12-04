import AVFoundation
import AppKit
import FyngarinCore
import SwiftUI

final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let onFinish: () -> Void

    init(coordinator: AppCoordinator, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Welcome to Fyngarin"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: OnboardingView(coordinator: coordinator, model: coordinator.model) { [weak self] in self?.finish() })
        window.center()
        window.delegate = self
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        window.orderOut(nil)
        onFinish()
    }

    func windowWillClose(_ notification: Notification) { onFinish() }
}

struct OnboardingView: View {
    let coordinator: AppCoordinator
    @ObservedObject var model: AppModel
    let done: () -> Void

    enum Step: Int, CaseIterable { case welcome, camera, accessibility, setup, calibrate, practice, finish }
    @State private var step: Step = .welcome
    @State private var practiceStart = Date()

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step.rawValue), total: Double(Step.allCases.count - 1))
                .padding(.horizontal, 28).padding(.top, 20)
            Group {
                switch step {
                case .welcome: welcome
                case .camera: camera
                case .accessibility: accessibility
                case .setup: setup
                case .calibrate: calibrate
                case .practice: practice
                case .finish: finish
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(28)
            Divider()
            HStack {
                if step != .welcome && step != .finish { Button("Back") { move(-1) } }
                Spacer()
                if step == .calibrate || step == .practice { Button("Skip") { move(1) } }
                Button(step == .finish ? "Start using Fyngarin" : "Continue") { step == .finish ? done() : move(1) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
            }
            .padding(16)
        }
    }

    private var canContinue: Bool {
        switch step {
        case .camera: return model.cameraAuthorized
        case .accessibility: return model.accessibilityTrusted
        default: return true
        }
    }

    private func move(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        if next == .practice { practiceStart = Date() }
        step = next
    }

    private func title(_ text: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.largeTitle.bold())
            Text(subtitle).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 12)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Your Mac, by hand", "Fyngarin turns your camera into a touch sensor: point to move, pinch to tap.")
            Label("Pinch your thumb and index finger to click", systemImage: "hand.tap")
            Label("Pinch and move to drag; hold the pinch to right-click", systemImage: "hand.draw")
            Label("Two fingers together to scroll", systemImage: "arrow.up.and.down")
            Label("Hold a fist, or press \(KillSwitch.displayString), to pause any time", systemImage: "hand.raised")
            Text("Everything runs on this Mac. Video is never saved or sent anywhere.").foregroundStyle(.secondary).padding(.top, 8)
        }
        .font(.title3)
    }

    private var camera: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Allow the camera", "Fyngarin needs to see your hand. Frames are analysed in memory and discarded.")
            StatusRow(
                ok: model.cameraAuthorized, title: model.cameraAuthorized ? "Camera allowed" : "Camera not allowed yet",
                detail: model.cameraError ?? "Click Allow, then choose Allow in the system prompt.")
            if !model.cameraAuthorized {
                HStack {
                    Button("Allow Camera") { coordinator.requestCameraAndStart() }.buttonStyle(.borderedProminent)
                    if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                        Button("Open Camera Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                        }
                    }
                }
            }
        }
    }

    private var accessibility: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Allow pointer control", "macOS asks you to approve apps that move the pointer and click (Accessibility).")
            StatusRow(
                ok: model.accessibilityTrusted, title: model.accessibilityTrusted ? "Pointer control allowed" : "Waiting for approval",
                detail: "In System Settings ▸ Privacy & Security ▸ Accessibility, switch Fyngarin on. This page updates by itself.")
            if !model.accessibilityTrusted {
                Button("Open Accessibility Settings…") { coordinator.updateTrust(prompt: true) }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Check your setup", "Sit at arm's length and raise one hand in front of the screen.")
            StatusRow(
                ok: model.handVisible, title: model.handVisible ? "Hand found" : "Looking for your hand…",
                detail: model.handVisible ? "Great — the ring follows your hand." : "Keep your palm facing the screen, fingers visible.")
            StatusRow(
                ok: model.snapshot.lighting == .normal || model.snapshot.lighting == .bright,
                title: "Light: \(model.snapshot.lighting.label)",
                detail: lightingAdvice)
            if let profile = model.cameraProfile {
                Label(profile.summary, systemImage: "camera").foregroundStyle(.secondary)
            }
            ForEach(model.videoEffectWarnings, id: \.self) { warning in
                HStack {
                    Label(warning.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Fix…") { CameraManager.showVideoEffectsSettings() }
                }
            }
        }
    }

    private var lightingAdvice: String {
        switch model.snapshot.lighting {
        case .normal, .bright: return "Good light for tracking."
        case .dim: return "A little dark: tracking still works; a lamp facing you helps."
        case .dark: return "Very dark: turn on a light, use your iPhone as the camera, or enable the Edge Light in Settings."
        case .backlit: return "A bright light is behind you: Fyngarin adjusts exposure, but facing the light works best."
        }
    }

    private var calibrate: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Calibrate (30 seconds)", "Point at four targets and pinch on each. This lines up your reach with the screen.")
            StatusRow(
                ok: model.hasCalibration, title: model.hasCalibration ? "Calibrated" : "Not calibrated yet",
                detail: "You can skip this and use the default reach area; calibrating makes taps land more precisely.")
            Button(model.hasCalibration ? "Calibrate again" : "Start calibration") { coordinator.startCalibration() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.handVisible && !model.hasCalibration)
        }
    }

    private func practiced(_ kind: ActivityEvent.Kind) -> Bool {
        model.activityLog.contains { $0.kind == kind && $0.date >= practiceStart }
    }

    @State private var practiceButtonTaps = 0

    private var practice: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Practice", "Try each gesture. Ticks appear as Fyngarin recognises them.")
            practiceRow(model.handVisible || practiced(.tap), "Move the ring around with your hand")
            HStack {
                practiceRow(practiceButtonTaps > 0, "Pinch to click this button →")
                Button("Tap me (\(practiceButtonTaps))") { practiceButtonTaps += 1 }.controlSize(.large)
            }
            practiceRow(practiced(.scroll), "Hold index + middle together and move up or down to scroll")
            practiceRow(practiced(.rightClick), "Pinch and hold still for a moment: right-click")
            practiceRow(practiced(.pause), "Hold a fist for 1 second to pause, and again to resume")
        }
    }

    private func practiceRow(_ done: Bool, _ text: String) -> some View {
        Label(text, systemImage: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? .green : .primary)
            .font(.title3)
    }

    private var finish: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("You're set", "Fyngarin lives in the menu bar (✋).")
            Label("Change gestures, presets and per-app bindings in Settings ▸ Gestures", systemImage: "slider.horizontal.3")
            Label("Pause any time: hold a fist or press \(KillSwitch.displayString)", systemImage: "hand.raised")
            Label("Recalibrate if you move the camera or change displays", systemImage: "scope")
            Toggle(
                "Open Fyngarin at login",
                isOn: Binding(get: { coordinator.launchAtLogin }, set: { _ in coordinator.toggleLaunchAtLogin() }))
        }
        .font(.title3)
    }
}

/// Writes a plain-text diagnostics report (settings, devices, recent logs; never images or keys).
enum Diagnostics {
    static func report(model: AppModel) -> String {
        var lines: [String] = []
        let info = ProcessInfo.processInfo
        lines.append("Fyngarin \(Bundle.main.shortVersion) — \(Date())")
        lines.append(
            "macOS \(info.operatingSystemVersionString), thermal \(info.thermalState.rawValue), low power \(info.isLowPowerModeEnabled)")
        lines.append("Camera authorized: \(model.cameraAuthorized), Accessibility: \(model.accessibilityTrusted)")
        lines.append("Camera: \(model.cameraProfile?.summary ?? "none"), error: \(model.cameraError ?? "none")")
        lines.append("Video effects: \(model.videoEffectWarnings.map(\.rawValue))")
        lines.append("Displays:")
        model.displays.forEach { lines.append("  \($0.summary)\($0.uuid == model.activeDisplay?.uuid ? "  ← active" : "")") }
        let s = model.snapshot
        lines.append(
            String(
                format: "Pipeline: %.0f fps camera, %.0f analysed, tracker %.1f ms, pipeline %.1f ms, light %@", s.fps, s.analysedFPS,
                s.trackerMs,
                s.pipelineMs, s.lighting.rawValue))
        if let data = try? JSONEncoder().encode(model.settings), let json = String(data: data, encoding: .utf8) {
            lines.append("Settings: \(json)")
        }
        lines.append("\n--- Recent log ---")
        lines.append(recentLog())
        return lines.joined(separator: "\n")
    }

    private static func recentLog() -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = ["show", "--style", "compact", "--last", "2h", "--predicate", "subsystem == \"\(Log.subsystem)\""]
        let pipe = Pipe()
        task.standardOutput = pipe
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return String(decoding: data.suffix(200_000), as: UTF8.self)
        } catch {
            return "(log unavailable: \(error.localizedDescription))"
        }
    }

    static func export(model: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Fyngarin-diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? report(model: model).write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
