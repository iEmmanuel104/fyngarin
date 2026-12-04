import Foundation

/// Writes HandFrames as JSON Lines, for replay tests and tracker A/B comparisons.
/// Thread-safe: `append` may be called from the capture queue while the UI starts/stops.
public final class SessionRecorder {
    private var handle: FileHandle?
    private var currentURL: URL?
    private let encoder = JSONEncoder()
    private let queue = DispatchQueue(label: "fyngarin.recorder")
    private let lock = NSLock()
    private var recording = false

    public init() {}

    public var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return recording
    }

    public var url: URL? {
        lock.lock(); defer { lock.unlock() }
        return currentURL
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Fyngarin/recordings", isDirectory: true)
    }

    @discardableResult
    public func start(directory: URL = SessionRecorder.defaultDirectory, label: String = "session") throws -> URL {
        stop()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let file = directory.appendingPathComponent("\(label)-\(stamp).jsonl")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let newHandle = try FileHandle(forWritingTo: file)
        queue.sync { handle = newHandle }
        lock.lock(); recording = true; currentURL = file; lock.unlock()
        return file
    }

    public func append(_ frame: HandFrame) {
        guard isRecording else { return }
        queue.async { [self] in
            guard let handle, var data = try? encoder.encode(frame) else { return }
            data.append(0x0A)
            try? handle.write(contentsOf: data)
        }
    }

    public func stop() {
        lock.lock(); recording = false; lock.unlock()
        queue.sync {
            try? handle?.close()
            handle = nil
        }
    }

    public static func load(_ url: URL) throws -> [HandFrame] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        return try text.split(separator: "\n").map { try decoder.decode(HandFrame.self, from: Data($0.utf8)) }
    }
}

/// Runs recorded frames through a fresh GestureEngine (deterministic; used by tests).
public enum ReplayRunner {
    public static func run(
        _ frames: [HandFrame], config: GestureConfig = GestureConfig(), preference: HandPreference = .any, adaptToLighting: Bool = true
    ) -> [GestureEvent] {
        let engine = GestureEngine(config: config)
        engine.handPreference = preference
        var events: [GestureEvent] = []
        for frame in frames {
            if adaptToLighting, let lighting = frame.lighting {
                let adapted = config.adapted(to: lighting)
                if adapted != engine.config { engine.config = adapted }
            }
            events += engine.process(hands: frame.hands, timestamp: frame.timestamp, suppressed: frame.suppressed).events
        }
        return events
    }
}
