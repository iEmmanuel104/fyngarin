import AppKit
import FyngarinCore
import FyngarinVoice

/// Fyngarin's link to a separately installed VoiceStudio app (local voices and recognition).
/// Everything here degrades to Apple's built-in speech when VoiceStudio is missing, closed or slow.
final class VoiceStudioBridge: @unchecked Sendable {
    enum Status: Equatable {
        case notInstalled
        case notRunning
        case starting
        case running(VoiceStudioDiscovery)

        var label: String {
            switch self {
            case .notInstalled: return "Not installed"
            case .notRunning: return "Installed, not running"
            case .starting: return "Starting…"
            case .running(let info): return "Running" + (info.version.map { " (v\($0))" } ?? "")
            }
        }

        var isRunning: Bool { if case .running = self { return true } else { return false } }
    }

    static let downloadURL = URL(string: "https://github.com/debpalash/VoiceStudio/releases/latest")!
    static let installCommand =
        "brew tap debpalash/tap && brew trust --cask debpalash/tap/voicestudio && brew install --cask debpalash/tap/voicestudio"

    private let lock = NSLock()
    private var settings = VoiceSettings()
    private var _client = VoiceStudioClient()
    private var _speaker: VoiceStudioSpeaker
    private var launchedAt: Date?
    private var warnedFallback = false
    private var _lastError: VoiceStudioError?

    /// Why the last VoiceStudio reply didn't play (for Settings ▸ Test voice).
    var lastError: VoiceStudioError? { lock.withLock { _lastError } }

    /// Shown once per session when a reply falls back to the system voice.
    var onFallback: ((String) -> Void)?

    init() {
        _speaker = VoiceStudioSpeaker(client: _client)
    }

    var client: VoiceStudioClient { lock.withLock { _client } }
    private var speaker: VoiceStudioSpeaker { lock.withLock { _speaker } }

    func apply(_ settings: VoiceSettings) {
        lock.withLock {
            self.settings = settings
            if _client.baseURL != Self.url(from: settings) {
                _speaker.stop()
                _client = Self.makeClient(settings)
                _speaker = VoiceStudioSpeaker(client: _client)
            }
        }
    }

    /// Rebuilds the client after the remote API key changes.
    func reloadKey() {
        lock.withLock {
            _speaker.stop()
            _client = Self.makeClient(settings)
            _speaker = VoiceStudioSpeaker(client: _client)
        }
    }

    private static func makeClient(_ settings: VoiceSettings) -> VoiceStudioClient {
        VoiceStudioClient(baseURL: url(from: settings), apiKey: KeychainStore.read(VoiceStudioClient.keychainAccount))
    }

    static func url(from settings: VoiceSettings) -> URL {
        let trimmed = settings.voiceStudioURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil
        else { return VoiceStudioClient.defaultURL }
        return url
    }

    // MARK: Install / launch

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: VoiceStudioClient.bundleIdentifier) }
    static var isInstalled: Bool { appURL != nil }

    private var isLocal: Bool { VoiceStudioClient.isLoopback(client.baseURL) }

    func status() async -> Status {
        if let info = await client.discover() { return .running(info) }
        if isLocal && !Self.isInstalled { return .notInstalled }
        if let launchedAt = lock.withLock({ launchedAt }), Date().timeIntervalSince(launchedAt) < 90 { return .starting }
        return .notRunning
    }

    /// Opens VoiceStudio in the background (no window comes forward). Safe to call repeatedly.
    func launch() {
        guard isLocal, let url = Self.appURL else { return }
        let recently = lock.withLock { () -> Bool in
            if let launchedAt, Date().timeIntervalSince(launchedAt) < 30 { return true }
            launchedAt = Date()
            return false
        }
        guard !recently else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { Log.voice.error("Couldn't start VoiceStudio: \(error.localizedDescription, privacy: .public)") }
        }
        Log.voice.info("Starting VoiceStudio in the background")
    }

    /// Starts VoiceStudio when the settings use it and it isn't up yet (e.g. at launch).
    func warmUp() {
        let wants = lock.withLock { settings.usesVoiceStudio && settings.launchVoiceStudio }
        guard wants else { return }
        Task {
            if await client.discover() == nil { launch() }
        }
    }

    /// Waits for VoiceStudio's API (after `launch`), up to `timeout`.
    func waitUntilRunning(timeout: TimeInterval = 20) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await client.discover(timeout: 1) != nil { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    // MARK: Speaking

    /// Speaks with VoiceStudio and returns the time to first audio, or nil (without speaking)
    /// if it can't, so the caller uses the system voice.
    @discardableResult
    func speak(_ text: String) async -> TimeInterval? {
        let (voice, launchAllowed) = lock.withLock { (settings.voiceStudioVoice, settings.launchVoiceStudio) }
        guard await client.discover() != nil else {
            lock.withLock { _lastError = .notRunning }
            if launchAllowed { launch() }
            fallback("VoiceStudio isn't running" + (launchAllowed && Self.isInstalled ? " yet; starting it now." : "."))
            return nil
        }
        do {
            let latency = try await speaker.speak(text, voice: voice)
            lock.withLock { _lastError = nil }
            return latency
        } catch {
            Log.voice.error("VoiceStudio speech failed: \(error.localizedDescription, privacy: .public)")
            let studioError = error as? VoiceStudioError
            lock.withLock { _lastError = studioError ?? .server(0, error.localizedDescription) }
            fallback(
                studioError?.needsSetupInVoiceStudio == true
                    ? "VoiceStudio needs setup (open it ▸ Model Catalogue)." : error.localizedDescription)
            return nil
        }
    }

    func stopSpeaking() { speaker.stop() }

    private func fallback(_ reason: String) {
        let first = lock.withLock { () -> Bool in
            defer { warnedFallback = true }
            return !warnedFallback
        }
        if first { onFallback?("Using the macOS voice: \(reason)") }
    }
}
