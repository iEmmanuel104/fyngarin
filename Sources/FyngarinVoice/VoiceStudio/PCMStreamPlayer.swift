import AVFoundation
import Foundation

/// Turns a byte stream of Int16 little-endian mono PCM into Float32 samples,
/// carrying an odd trailing byte over to the next chunk.
struct PCM16Reassembler {
    private var carry: UInt8?

    mutating func samples(from chunk: Data) -> [Float] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(chunk.count + 1)
        if let carry { bytes.append(carry) }
        bytes.append(contentsOf: chunk)
        carry = bytes.count % 2 == 1 ? bytes.removeLast() : nil
        var out = [Float](repeating: 0, count: bytes.count / 2)
        for i in 0..<out.count {
            let value = Int16(bitPattern: UInt16(bytes[2 * i]) | (UInt16(bytes[2 * i + 1]) << 8))
            out[i] = Float(value) / 32768
        }
        return out
    }

    var hasLeftover: Bool { carry != nil }
}

/// Plays streamed PCM speech as it arrives (AVAudioEngine + player node).
public final class PCMStreamPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var reassembler = PCM16Reassembler()
    private let lock = NSLock()
    private var scheduled = 0
    private var played = 0
    private var finished: CheckedContinuation<Void, Never>?
    private var stopped = false

    public init(sampleRate: Double = VoiceStudioClient.speechSampleRate) {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    public func start() throws {
        engine.prepare()
        try engine.start()
        player.play()
    }

    /// Queues a chunk; returns the number of samples queued.
    @discardableResult
    public func enqueue(_ chunk: Data) -> Int {
        let samples = lock.withLock { reassembler.samples(from: chunk) }
        guard !samples.isEmpty, !lock.withLock({ stopped }),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return 0 }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        lock.withLock { scheduled += 1 }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.bufferDone()
        }
        return samples.count
    }

    private func bufferDone() {
        let resume = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            played += 1
            guard played >= scheduled, let finished else { return nil }
            self.finished = nil
            return finished
        }
        resume?.resume()
    }

    /// Waits until everything queued has been heard, then stops the engine.
    public func drain() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let done = lock.withLock { () -> Bool in
                if played >= scheduled || stopped { return true }
                finished = continuation
                return false
            }
            if done { continuation.resume() }
        }
        stop()
    }

    public func stop() {
        let resume = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            stopped = true
            defer { finished = nil }
            return finished
        }
        player.stop()
        engine.stop()
        resume?.resume()
    }
}
