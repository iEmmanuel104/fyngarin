import Foundation
import FyngarinCore

/// Finds a wake phrase in a transcript and returns what was said after it.
public enum WakePhrase {
    public static let defaults = ["hey jarvis", "hi jarvis", "ok jarvis", "okay jarvis", "hey fyngarin"]

    /// Returns the words after the last wake phrase, or nil if none was said.
    public static func match(in transcript: String, phrases: [String] = defaults) -> String? {
        let normalized = transcript.lowercased()
            .map { $0.isLetter || $0.isNumber || $0 == "." || $0 == " " ? $0 : " " }
        let text = String(normalized).split(separator: " ").joined(separator: " ")
        var best: Range<String.Index>?
        for phrase in phrases {
            if let r = text.range(of: phrase, options: .backwards), best == nil || r.lowerBound > best!.lowerBound { best = r }
        }
        guard let best else { return nil }
        return String(text[best.upperBound...]).trimmingCharacters(in: .whitespaces)
    }
}

/// Wake word on Apple's on-device speech recognizer: listens continuously, and when it hears
/// "hey Jarvis" it keeps listening until you pause, so "Hey Jarvis, open Safari" works in one go.
/// Nothing is stored; segments restart every minute so memory stays flat.
public final class WakeWordDetector: @unchecked Sendable {
    public let locale: Locale
    public var phrases: [String]
    /// Called with the live transcript after the wake phrase (for the HUD).
    public var onFollowUp: (@Sendable (String) -> Void)?
    private var task: Task<Void, Never>?
    private let lock = NSLock()
    private var running = false

    public init(locale: Locale = .current, phrases: [String] = WakePhrase.defaults) {
        self.locale = locale
        self.phrases = phrases
    }

    public var isRunning: Bool { lock.withLock { running } }

    /// `onDetect` receives what was said after the wake phrase ("" if nothing yet). Detection
    /// is paused until it returns.
    public func start(onDetect: @escaping @Sendable (String) async -> Void) async throws {
        try await TranscriptionSession.ensureAssets(locale: locale)
        lock.withLock { running = true }
        task = Task { [weak self] in
            while let self, self.isRunning, !Task.isCancelled {
                do {
                    if let followUp = try await self.runSegment() { await onDetect(followUp) }
                } catch {
                    Log.voice.error("Wake word segment failed: \(error.localizedDescription, privacy: .public)")
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
    }

    public func stop() {
        lock.withLock { running = false }
        task?.cancel()
        task = nil
    }

    /// One listening segment (≤ 60 s). Returns the follow-up text when the wake phrase was heard.
    private func runSegment() async throws -> String? {
        let session = TranscriptionSession()
        let phrases = self.phrases
        let heard = WakeFlag()
        try await session.start(
            locale: locale,
            onText: { text in if WakePhrase.match(in: text, phrases: phrases) != nil { heard.set() } },
            onLevel: nil)
        let start = Date()
        while !heard.value, isRunning, Date().timeIntervalSince(start) < 60 {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard heard.value, isRunning else {
            _ = await session.finish()
            return nil
        }
        // Heard the wake phrase: keep listening for the request until a pause.
        let baseline = await session.collector.full
        let onFollowUp = self.onFollowUp
        let relay = Task {
            while !Task.isCancelled {
                let text = await session.collector.full
                onFollowUp?(WakePhrase.match(in: text, phrases: phrases) ?? "")
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        try await waitForPause(session, maxDuration: 8, silenceTimeout: 1.1, giveUpWithoutSpeech: 1.6, since: baseline) { !self.isRunning }
        relay.cancel()
        let text = await session.finish()
        return WakePhrase.match(in: text, phrases: phrases) ?? ""
    }
}

private final class WakeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}
