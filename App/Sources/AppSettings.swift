import CoreGraphics
import Foundation
import FyngarinCore

/// Persisted user settings (UserDefaults, JSON). Unknown or missing keys fall back to defaults,
/// and older schema versions are migrated on load.
struct AppSettings: Codable, Equatable {
    /// v2: Edge Light became opt-in. v3: bindings, sensitivity, display target, calibrations per camera+display.
    static let currentVersion = 3
    var version = AppSettings.currentVersion

    // Camera
    var cameraID: String?
    var frameRate = 30.0
    var mirror = true
    var enhancement = true
    var adaptiveProfiles = true
    var edgeLight: EdgeLightController.Mode = .off

    // Gestures
    var hand: HandPreference = .right
    var sensitivity: Sensitivity = .balanced
    var bindings = GestureBindings()
    var scrollSpeed = 1.0
    var invertScroll = false

    // Display
    var displayTarget: DisplayTarget = .main
    var smoothPointer = true
    /// Size of the reach area in front of the camera (fraction of the frame) when not calibrated.
    var activeZone = ScreenMapper().activeZone
    /// Calibration homographies keyed by `calibrationKey(cameraID:displayUUID:)`.
    var calibrations: [String: Homography] = [:]

    // Behaviour
    var yieldToInput = true
    var showRing = true
    var showHints = true
    /// Successful taps before the "pinch to click" hint retires.
    var hintTapsRemaining = 8
    var onboardingCompleted = false

    // Voice & assistant
    var voice = VoiceSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        cameraID = try? c.decodeIfPresent(String.self, forKey: .cameraID)
        frameRate = value(.frameRate, d.frameRate)
        mirror = value(.mirror, d.mirror)
        enhancement = value(.enhancement, d.enhancement)
        adaptiveProfiles = value(.adaptiveProfiles, d.adaptiveProfiles)
        edgeLight = value(.edgeLight, d.edgeLight)
        hand = value(.hand, d.hand)
        sensitivity = value(.sensitivity, d.sensitivity)
        bindings = value(.bindings, d.bindings)
        scrollSpeed = value(.scrollSpeed, d.scrollSpeed)
        invertScroll = value(.invertScroll, d.invertScroll)
        displayTarget = value(.displayTarget, d.displayTarget)
        smoothPointer = value(.smoothPointer, d.smoothPointer)
        activeZone = value(.activeZone, d.activeZone)
        calibrations = value(.calibrations, d.calibrations)
        yieldToInput = value(.yieldToInput, d.yieldToInput)
        showRing = value(.showRing, d.showRing)
        showHints = value(.showHints, d.showHints)
        hintTapsRemaining = value(.hintTapsRemaining, d.hintTapsRemaining)
        onboardingCompleted = value(.onboardingCompleted, d.onboardingCompleted)
        voice = value(.voice, d.voice)

        let saved = value(.version, 1)
        if saved < 2 {
            // v1 defaulted the Edge Light to automatic, which put a white border on screen unasked.
            edgeLight = .off
        }
        if saved < 3 {
            // v1/v2 keyed calibrations by camera only; they were made against the main display.
            let main = DisplayProfile.uuidString(for: CGMainDisplayID())
            calibrations = Dictionary(
                uniqueKeysWithValues: calibrations.map { key, value in
                    (key.contains("|") ? key : calibrationKey(cameraID: key, displayUUID: main), value)
                })
            // Anyone upgrading has already used the app; don't force onboarding on them.
            onboardingCompleted = true
            if let legacyRing = try? c.decodeIfPresent(Bool.self, forKey: .legacyShowOverlay) { showRing = legacyRing }
        }
        version = AppSettings.currentVersion
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(cameraID, forKey: .cameraID)
        try c.encode(frameRate, forKey: .frameRate)
        try c.encode(mirror, forKey: .mirror)
        try c.encode(enhancement, forKey: .enhancement)
        try c.encode(adaptiveProfiles, forKey: .adaptiveProfiles)
        try c.encode(edgeLight, forKey: .edgeLight)
        try c.encode(hand, forKey: .hand)
        try c.encode(sensitivity, forKey: .sensitivity)
        try c.encode(bindings, forKey: .bindings)
        try c.encode(scrollSpeed, forKey: .scrollSpeed)
        try c.encode(invertScroll, forKey: .invertScroll)
        try c.encode(displayTarget, forKey: .displayTarget)
        try c.encode(smoothPointer, forKey: .smoothPointer)
        try c.encode(activeZone, forKey: .activeZone)
        try c.encode(calibrations, forKey: .calibrations)
        try c.encode(yieldToInput, forKey: .yieldToInput)
        try c.encode(showRing, forKey: .showRing)
        try c.encode(showHints, forKey: .showHints)
        try c.encode(hintTapsRemaining, forKey: .hintTapsRemaining)
        try c.encode(onboardingCompleted, forKey: .onboardingCompleted)
        try c.encode(voice, forKey: .voice)
    }

    enum CodingKeys: String, CodingKey {
        case version, cameraID, frameRate, mirror, enhancement, adaptiveProfiles, edgeLight
        case hand, sensitivity, bindings, scrollSpeed, invertScroll
        case displayTarget, smoothPointer, activeZone, calibrations
        case yieldToInput, showRing, showHints, hintTapsRemaining, onboardingCompleted
        case voice
        case legacyShowOverlay = "showOverlay"
    }

    /// The gesture configuration these settings produce (before lighting adaptation).
    func gestureConfig(forApp bundleID: String?) -> GestureConfig {
        var config = GestureConfig()
        sensitivity.apply(to: &config)
        config.scrollGain *= scrollSpeed
        bindings.set(for: bundleID).apply(to: &config)
        return config
    }

    private static let key = "fyngarin.settings.v1"

    static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: key) else { return AppSettings() }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            // Corrupt settings: keep a copy for diagnostics and start fresh rather than crash.
            Log.app.error("Settings unreadable, using defaults: \(error.localizedDescription, privacy: .public)")
            defaults.set(data, forKey: key + ".corrupt")
            return AppSettings()
        }
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Voice and assistant settings (used from M3 on).
struct VoiceSettings: Codable, Equatable {
    enum Provider: String, Codable, CaseIterable {
        case onDevice, claude
        var label: String { self == .onDevice ? "Apple on-device (private, free)" : "Claude (your Anthropic API key)" }
    }

    /// Who speaks replies.
    enum SpeechOutput: String, Codable, CaseIterable {
        case system, voiceStudio
        var label: String { self == .system ? "macOS voice" : "VoiceStudio (natural, local)" }
    }

    /// Who recognizes push-to-talk speech. The wake word always uses Apple's recognizer.
    enum Recognizer: String, Codable, CaseIterable {
        case apple, voiceStudio
        var label: String { self == .apple ? "Apple on-device" : "VoiceStudio (Whisper-class, local)" }
    }

    var enabled = false
    var wakeWord = false
    var speakReplies = true
    var provider: Provider = .onDevice
    var confirmRisky = true
    var speechOutput: SpeechOutput = .system
    var recognizer: Recognizer = .apple
    /// VoiceStudio voice-profile id (nil = VoiceStudio's default voice).
    var voiceStudioVoice: String?
    /// VoiceStudio's service root. Loopback by default; a remote backend needs https for its key.
    var voiceStudioURL = "http://127.0.0.1:3900"
    /// Open VoiceStudio in the background when Fyngarin needs it.
    var launchVoiceStudio = true

    var usesVoiceStudio: Bool { speechOutput == .voiceStudio || recognizer == .voiceStudio }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        wakeWord = (try? c.decodeIfPresent(Bool.self, forKey: .wakeWord)) ?? d.wakeWord
        speakReplies = (try? c.decodeIfPresent(Bool.self, forKey: .speakReplies)) ?? d.speakReplies
        provider = (try? c.decodeIfPresent(Provider.self, forKey: .provider)) ?? d.provider
        confirmRisky = (try? c.decodeIfPresent(Bool.self, forKey: .confirmRisky)) ?? d.confirmRisky
        speechOutput = (try? c.decodeIfPresent(SpeechOutput.self, forKey: .speechOutput)) ?? d.speechOutput
        recognizer = (try? c.decodeIfPresent(Recognizer.self, forKey: .recognizer)) ?? d.recognizer
        voiceStudioVoice = (try? c.decodeIfPresent(String.self, forKey: .voiceStudioVoice)) ?? d.voiceStudioVoice
        voiceStudioURL = (try? c.decodeIfPresent(String.self, forKey: .voiceStudioURL)) ?? d.voiceStudioURL
        launchVoiceStudio = (try? c.decodeIfPresent(Bool.self, forKey: .launchVoiceStudio)) ?? d.launchVoiceStudio
    }
}
