import AVFoundation
import Foundation
import FyngarinCore
import Speech

public enum SpeechListenerError: Error, LocalizedError {
    case unsupportedLocale
    case noAudioFormat
    case microphoneUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale: return "Speech recognition doesn't support this language on this Mac."
        case .noAudioFormat: return "Couldn't set up audio for speech recognition."
        case .microphoneUnavailable: return "The microphone isn't available."
        }
    }
}

/// What push-to-talk needs from a live recognizer (Apple on-device or VoiceStudio).
protocol LiveTranscription: AnyObject, Sendable {
    var collector: TranscriptCollector { get }
    var meter: LevelMeter { get }
    /// True when the recognizer may not report text until the end, so speech is detected from the audio level.
    var endpointsOnAudio: Bool { get }
}

/// One live transcription: microphone → converter → SpeechAnalyzer/SpeechTranscriber (on-device).
/// Shared by push-to-talk listening and the wake word.
final class TranscriptionSession: LiveTranscription, @unchecked Sendable {
    let collector = TranscriptCollector()
    let meter = LevelMeter()
    let endpointsOnAudio = false
    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    static func makeTranscriber(locale: Locale) async throws -> SpeechTranscriber {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw SpeechListenerError.unsupportedLocale
        }
        return SpeechTranscriber(
            locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// Installs the on-device speech model for the locale if needed (one-time download).
    static func ensureAssets(locale: Locale) async throws {
        let transcriber = try await makeTranscriber(locale: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Log.voice.info("Downloading speech model for \(locale.identifier, privacy: .public)")
            try await request.downloadAndInstall()
        }
    }

    func start(locale: Locale, onText: (@Sendable (String) -> Void)?, onLevel: (@Sendable (Float) -> Void)?) async throws {
        let transcriber = try await Self.makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechListenerError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.continuation = continuation

        let collector = self.collector
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let full = await collector.update(String(result.text.characters), isFinal: result.isFinal)
                    onText?(full)
                }
            } catch {
                Log.voice.error("Transcription error: \(error.localizedDescription, privacy: .public)")
            }
        }

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, let converter = AVAudioConverter(from: inputFormat, to: format) else {
            throw SpeechListenerError.microphoneUnavailable
        }
        let meter = self.meter
        try input.installTapThrowing(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            onLevel?(meter.update(buffer))
            if let converted = AudioConversion.convert(buffer, with: converter, to: format) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
        engine.prepare()
        try engine.start()
    }

    /// Stops the microphone and waits for the final transcript.
    func finish() async -> String {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        return await collector.full.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Push-to-talk listening: captures one utterance and returns its text.
public final class SpeechListener: @unchecked Sendable {
    /// Live transcript while speaking.
    public var onPartial: (@Sendable (String) -> Void)?
    /// Input level 0…1 for a meter.
    public var onLevel: (@Sendable (Float) -> Void)?

    public let locale: Locale
    /// When set, push-to-talk is recognized by VoiceStudio instead of Apple's on-device model.
    /// Falls back to Apple automatically if VoiceStudio can't be reached.
    public var voiceStudio: VoiceStudioClient?
    /// Which recognizer handled the last `listen()` ("Apple" or "VoiceStudio").
    public private(set) var lastRecognizer = "Apple"
    private let lock = NSLock()
    private var stopRequested = false
    private var cancelled = false

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public static var isAvailable: Bool { SpeechTranscriber.isAvailable }

    public func prepare() async throws { try await TranscriptionSession.ensureAssets(locale: locale) }

    /// Ends the utterance now (e.g. the push-to-talk key pressed again).
    public func stop() { lock.withLock { stopRequested = true } }

    /// Abandons the utterance; `listen()` returns "".
    public func cancel() {
        lock.withLock {
            cancelled = true
            stopRequested = true
        }
    }

    /// Listens until the speaker pauses (`silenceTimeout`) or `maxDuration` passes.
    public func listen(maxDuration: TimeInterval = 8, silenceTimeout: TimeInterval = 1.1) async throws -> String {
        lock.withLock {
            stopRequested = false
            cancelled = false
        }
        if let client = voiceStudio, await client.discover() != nil {
            do {
                return try await listenWithVoiceStudio(client, maxDuration: maxDuration, silenceTimeout: silenceTimeout)
            } catch VoiceStudioListenError.couldNotStart(let error) {
                // Nothing was captured yet: listen on Apple's model instead.
                Log.voice.error("VoiceStudio recognition couldn't start, using Apple: \(error.localizedDescription, privacy: .public)")
                if lock.withLock({ cancelled }) { return "" }
            }
        }
        lastRecognizer = "Apple"
        try await prepare()
        let session = TranscriptionSession()
        try await session.start(locale: locale, onText: onPartial, onLevel: onLevel)
        try await waitForPause(session, maxDuration: maxDuration, silenceTimeout: silenceTimeout, giveUpWithoutSpeech: 5) {
            self.lock.withLock { self.stopRequested }
        }
        let text = await session.finish()
        return lock.withLock { cancelled } ? "" : text
    }

    private func listenWithVoiceStudio(_ client: VoiceStudioClient, maxDuration: TimeInterval, silenceTimeout: TimeInterval) async throws
        -> String
    {
        lastRecognizer = "VoiceStudio"
        let session = VoiceStudioLiveSession(client: client)
        do {
            try await session.start(onText: onPartial, onLevel: onLevel)
        } catch {
            throw VoiceStudioListenError.couldNotStart(error)
        }
        do {
            try await waitForPause(session, maxDuration: maxDuration, silenceTimeout: silenceTimeout, giveUpWithoutSpeech: 5) {
                self.lock.withLock { self.stopRequested }
            }
        } catch {
            session.abort()
            throw error
        }
        if lock.withLock({ cancelled }) {
            session.abort()
            return ""
        }
        let heardText = await session.collector.full
        if !session.meter.heardSpeech && heardText.isEmpty {
            session.abort()
            return ""
        }
        do {
            return try await session.finish()
        } catch {
            // The user already spoke: recognize the same audio on Apple's model instead of asking again.
            Log.voice.error("VoiceStudio recognition failed, re-recognizing on device: \(error.localizedDescription, privacy: .public)")
            lastRecognizer = "Apple (VoiceStudio failed)"
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("fyngarin-utterance-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: file) }
            try session.writeCapturedAudio(to: file)
            return try await transcribe(fileURL: file)
        }
    }

    /// Transcribes an audio file (self-test and voice regression tests).
    public func transcribe(fileURL: URL) async throws -> String {
        try await prepare()
        let transcriber = try await TranscriptionSession.makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechListenerError.noAudioFormat
        }
        let collector = TranscriptCollector()
        let resultsTask = Task {
            for try await result in transcriber.results {
                _ = await collector.update(String(result.text.characters), isFinal: result.isFinal)
            }
        }
        let file = try AVAudioFile(forReading: fileURL)
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw SpeechListenerError.noAudioFormat }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        while file.framePosition < file.length {
            let frames = AVAudioFrameCount(min(8192, file.length - file.framePosition))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { break }
            try file.read(into: buffer, frameCount: frames)
            if buffer.frameLength == 0 { break }
            if let converted = AudioConversion.convert(buffer, with: converter, to: format) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        _ = try? await resultsTask.value
        return await collector.full.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum VoiceStudioListenError: Error {
    case couldNotStart(Error)
}

/// Waits until speech has been heard and then a pause, or a limit is reached.
func waitForPause(
    _ session: some LiveTranscription, maxDuration: TimeInterval, silenceTimeout: TimeInterval, giveUpWithoutSpeech: TimeInterval,
    since baseline: String = "", shouldStop: () -> Bool
) async throws {
    let start = Date()
    var lastText = ""
    var lastChange = Date()
    while true {
        try await Task.sleep(nanoseconds: 50_000_000)
        let text = await session.collector.full
        if text != lastText {
            lastText = text
            lastChange = Date()
        }
        let elapsed = Date().timeIntervalSince(start)
        let newWords =
            (text.count > baseline.count && !text.dropFirst(baseline.count).trimmingCharacters(in: .whitespaces).isEmpty)
            || (session.endpointsOnAudio && session.meter.heardSpeech)
        let quiet = session.meter.quietFor >= silenceTimeout && Date().timeIntervalSince(lastChange) >= silenceTimeout * 0.8
        if shouldStop() || elapsed >= maxDuration || (newWords && quiet) || (!newWords && elapsed >= giveUpWithoutSpeech) { return }
    }
}

extension AVAudioNode {
    /// The macOS 27 tap API (reports errors instead of raising an exception).
    func installTapThrowing(
        onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block: @escaping AVAudioNodeTapBlock
    )
        throws
    {
        try __installTap(onBus: bus, bufferSize: bufferSize, format: format, error: (), block: block)
    }
}

enum AudioConversion {
    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}

/// Accumulates finalized segments plus the latest volatile segment.
actor TranscriptCollector {
    private var finalized = ""
    private var volatile = ""

    func update(_ text: String, isFinal: Bool) -> String {
        if isFinal {
            finalized += text
            volatile = ""
        } else {
            volatile = text
        }
        return full
    }

    var full: String { finalized + volatile }
}

/// RMS level with a speech/silence timer that adapts to the room's noise floor.
final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastLoud = Date()
    private var noiseFloor: Float = 0.005
    private var loudBuffers = 0

    var quietFor: TimeInterval { lock.withLock { Date().timeIntervalSince(lastLoud) } }
    /// True after a few loud buffers (~0.15 s of speech), so a click or bump doesn't count.
    var heardSpeech: Bool { lock.withLock { loudBuffers >= 3 } }

    func update(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        lock.withLock {
            noiseFloor = min(max(noiseFloor * 0.995 + rms * 0.005, 0.002), 0.05)
            if rms > noiseFloor * 3 {
                lastLoud = Date()
                loudBuffers += 1
            }
        }
        return min(1, rms * 12)
    }
}
