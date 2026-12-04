import Foundation
import FyngarinCore

/// Speaks text in a VoiceStudio voice, streaming audio as each sentence is synthesized.
/// `speak` throws *before any audio plays* when VoiceStudio is down, errors, or is too slow to start —
/// so the caller can fall back to the system voice without the user hearing both.
public final class VoiceStudioSpeaker: @unchecked Sendable {
    public let client: VoiceStudioClient
    private let lock = NSLock()
    private var player: PCMStreamPlayer?
    private var generation = 0

    public init(client: VoiceStudioClient) {
        self.client = client
    }

    /// Plays `text`; returns once playback ends (or is stopped). Reports time to first audio.
    @discardableResult
    public func speak(_ text: String, voice: String?, firstAudioTimeout: TimeInterval = 6) async throws -> TimeInterval {
        let started = Date()
        let myGeneration = lock.withLock { () -> Int in
            generation += 1
            return generation
        }
        stopPlayer()
        let box = IteratorBox(client.speechStream(text: text, voice: voice).makeAsyncIterator())
        // Wait for the first chunk, but not forever (a cold model can be slow to load).
        let first: Data? = try await withThrowingTaskGroup(of: Data?.self) { group in
            group.addTask { try await box.next() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(firstAudioTimeout * 1_000_000_000))
                throw VoiceStudioError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        guard let first, !first.isEmpty else { throw VoiceStudioError.noAudio }
        let latency = Date().timeIntervalSince(started)

        let player = PCMStreamPlayer()
        let current = lock.withLock { () -> Bool in
            guard generation == myGeneration else { return false }
            self.player = player
            return true
        }
        guard current else { return latency }
        try player.start()
        player.enqueue(first)
        do {
            while let chunk = try await box.next() {
                if lock.withLock({ generation != myGeneration }) { break }
                player.enqueue(chunk)
            }
        } catch {
            // Audio already started: keep what played, log the rest.
            Log.voice.error("VoiceStudio stream ended early: \(error.localizedDescription, privacy: .public)")
        }
        if lock.withLock({ generation == myGeneration }) { await player.drain() }
        return latency
    }

    /// Stops speaking now.
    public func stop() {
        lock.withLock { generation += 1 }
        stopPlayer()
    }

    private func stopPlayer() {
        let old = lock.withLock { () -> PCMStreamPlayer? in
            defer { player = nil }
            return player
        }
        old?.stop()
    }
}

/// Lets one async iterator be advanced from child tasks (only ever one at a time).
private final class IteratorBox: @unchecked Sendable {
    private var iterator: AsyncThrowingStream<Data, Error>.AsyncIterator
    init(_ iterator: AsyncThrowingStream<Data, Error>.AsyncIterator) { self.iterator = iterator }
    func next() async throws -> Data? { try await iterator.next() }
}
