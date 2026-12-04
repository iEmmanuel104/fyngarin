import AVFoundation
import Foundation
import FyngarinCore

/// One message from VoiceStudio's live transcription socket (protocol `voicestudio.speech.v1`).
enum VoiceStudioStreamMessage: Equatable {
    case started
    case partial(String)
    /// A finished utterance (streaming engines) — more audio may follow.
    case utterance(String)
    /// The authoritative whole-session transcript; the session is done.
    case summary(String)
    case error(String)
    case other

    static func parse(_ text: String) -> VoiceStudioStreamMessage {
        guard let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = json["type"] as? String
        else { return .other }
        let body = (json["text"] as? String) ?? ""
        switch type {
        case "session.started": return .started
        case "partial": return .partial(body)
        case "final":
            return (json["final_kind"] as? String) == "utterance" ? .utterance(body) : .summary(body)
        case "error":
            return .error((json["message"] as? String) ?? (json["error"] as? String) ?? (json["detail"] as? String) ?? "unknown error")
        default: return .other
        }
    }
}

/// Live speech-to-text over VoiceStudio's WebSocket: send 16 kHz mono Int16 PCM, get partials and a final transcript.
public final class VoiceStudioTranscriber: @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let lock = NSLock()
    private var utterances = ""
    private var partial = ""
    private var summary: String?
    private var failure: String?
    private var waiter: CheckedContinuation<Void, Never>?
    private var receiving: Task<Void, Never>?

    /// Called with the full running transcript whenever it changes.
    public var onText: (@Sendable (String) -> Void)?

    init(request: URLRequest, session: URLSession) {
        task = session.webSocketTask(with: request)
    }

    public var currentText: String { lock.withLock { joined() } }

    /// Finished utterances plus the in-progress partial. Call with `lock` held.
    private func joined() -> String {
        [utterances, partial].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    public func start() {
        task.resume()
        receiving = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    let message = try await self.task.receive()
                    if case .string(let text) = message { self.handle(.parse(text)) }
                } catch {
                    self.handle(.error(error.localizedDescription))
                    return
                }
            }
        }
    }

    func handle(_ message: VoiceStudioStreamMessage) {
        var resume: CheckedContinuation<Void, Never>?
        var changed: String?
        lock.withLock {
            switch message {
            case .partial(let text):
                partial = text
                changed = joined()
            case .utterance(let text):
                utterances += (utterances.isEmpty ? "" : " ") + text
                partial = ""
                changed = joined()
            case .summary(let text):
                summary = text
                resume = waiter
                waiter = nil
            case .error(let text):
                if summary == nil { failure = text }
                resume = waiter
                waiter = nil
            case .started, .other: break
            }
        }
        if let changed { onText?(changed) }
        resume?.resume()
    }

    public func send(_ pcm16: Data) {
        guard !pcm16.isEmpty else { return }
        task.send(.data(pcm16)) { error in
            if let error { Log.voice.debug("VoiceStudio send: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Ends the audio and waits for VoiceStudio's whole-session transcript.
    public func finish(timeout: TimeInterval = 15) async throws -> String {
        // Fire-and-forget: an awaited send can wait forever on a socket that never connected.
        task.send(.string(#"{"type":"input_audio.end"}"#)) { _ in }
        let done = lock.withLock { summary != nil || failure != nil }
        if !done {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.withLock {
                    if summary != nil || failure != nil { continuation.resume() } else { waiter = continuation }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self else { return }
                    let pending = self.lock.withLock { () -> CheckedContinuation<Void, Never>? in
                        defer { self.waiter = nil }
                        return self.waiter
                    }
                    pending?.resume()
                }
            }
        }
        close()
        return try lock.withLock {
            if let summary { return summary.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let failure { throw VoiceStudioError.server(0, failure) }
            // Timed out: use what we have rather than nothing.
            let soFar = joined()
            if soFar.isEmpty { throw VoiceStudioError.timeout }
            return soFar
        }
    }

    public func close() {
        receiving?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
    }
}

/// Microphone → 16 kHz Int16 → VoiceStudio socket, with the same level meter and transcript
/// collector as the on-device session, so push-to-talk end-of-speech detection is shared.
final class VoiceStudioLiveSession: LiveTranscription, @unchecked Sendable {
    let collector = TranscriptCollector()
    let meter = LevelMeter()
    let endpointsOnAudio = true
    private let engine = AVAudioEngine()
    private let transcriber: VoiceStudioTranscriber
    private let audioLock = NSLock()
    private var captured = Data()
    /// Everything sent so far (16 kHz mono Int16), kept so the utterance can be re-recognized on Apple's model.
    var capturedAudio: Data { audioLock.withLock { captured } }

    init(client: VoiceStudioClient) {
        transcriber = client.makeTranscriber()
    }

    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    func start(onText: (@Sendable (String) -> Void)?, onLevel: (@Sendable (Float) -> Void)?) async throws {
        let collector = self.collector
        transcriber.onText = { text in
            Task {
                _ = await collector.update(text, isFinal: false)
                onText?(text)
            }
        }
        transcriber.start()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, let converter = AVAudioConverter(from: inputFormat, to: Self.format) else {
            transcriber.close()
            throw SpeechListenerError.microphoneUnavailable
        }
        let meter = self.meter
        let transcriber = self.transcriber
        try input.installTapThrowing(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            onLevel?(meter.update(buffer))
            if let converted = AudioConversion.convert(buffer, with: converter, to: Self.format),
                let samples = converted.int16ChannelData?[0]
            {
                let data = Data(bytes: samples, count: Int(converted.frameLength) * 2)
                transcriber.send(data)
                self?.audioLock.withLock { self?.captured.append(data) }
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            transcriber.close()
            throw error
        }
    }

    func finish() async throws -> String {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return try await transcriber.finish()
    }

    /// Writes the captured audio as a 16 kHz WAV file (for a fallback recognizer).
    func writeCapturedAudio(to url: URL) throws {
        let data = capturedAudio
        let frames = AVAudioFrameCount(data.count / 2)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: frames) else {
            throw SpeechListenerError.noAudioFormat
        }
        buffer.frameLength = frames
        data.withUnsafeBytes { raw in
            buffer.int16ChannelData![0].update(from: raw.bindMemory(to: Int16.self).baseAddress!, count: Int(frames))
        }
        let file = try AVAudioFile(forWriting: url, settings: Self.format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try file.write(from: buffer)
    }

    func abort() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        transcriber.close()
    }
}
