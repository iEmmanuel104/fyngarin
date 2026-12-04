import AVFoundation
import CoreVideo
import Foundation

/// Records raw camera frames to a .mov test clip (only when the user explicitly starts it).
public final class ClipRecorder {
    private let queue = DispatchQueue(label: "fyngarin.cliprecorder")
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: Double?
    private let lock = NSLock()
    private var active = false
    public private(set) var url: URL?

    public init() {}

    public var isRecording: Bool { lock.withLock { active } }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
            "Fyngarin/clips", isDirectory: true)
    }

    public func start(url: URL, width: Int, height: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        queue.sync {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.startTime = nil
        }
        self.url = url
        lock.withLock { active = true }
    }

    /// Appends a frame (drops it if the encoder is busy).
    public func append(_ buffer: CVPixelBuffer, at time: Double) {
        guard isRecording else { return }
        queue.async { [self] in
            guard let input, let adaptor, input.isReadyForMoreMediaData else { return }
            if startTime == nil { startTime = time }
            let pts = CMTime(seconds: time - (startTime ?? time), preferredTimescale: 600)
            adaptor.append(buffer, withPresentationTime: pts)
        }
    }

    public func stop() async -> URL? {
        lock.withLock { active = false }
        let (writer, input) = queue.sync { (self.writer, self.input) }
        input?.markAsFinished()
        await writer?.finishWriting()
        queue.sync {
            self.writer = nil
            self.input = nil
            self.adaptor = nil
        }
        return url
    }
}

/// What a clip produced when replayed through the real pipeline.
public struct ReplaySummary: Codable, Equatable, Sendable {
    public var frames = 0
    public var framesWithHand = 0
    public var clicks = 0
    public var rightClicks = 0
    public var drags = 0
    public var scrolls = 0
    public var zooms = 0
    public var swipes = 0
    public var palmHolds = 0
    public var fistHolds = 0
    public var pauses = 0
    public var lighting: [String: Int] = [:]
    public var meanTrackerMs = 0.0

    public init() {}

    mutating func count(_ event: GestureEvent) {
        switch event {
        case .click: clicks += 1
        case .rightClick: rightClicks += 1
        case .touchDown: drags += 1
        case .scroll(_, _, .began): scrolls += 1
        case .zoom: zooms += 1
        case .gesture(let trigger, _):
            if trigger.isSwipe {
                swipes += 1
            } else if trigger == .palmHold {
                palmHolds += 1
            } else if trigger == .fistHold {
                fistHolds += 1
            }
        case .clutch: pauses += 1
        default: break
        }
    }
}

/// Feeds a video file through lighting analysis, enhancement, Vision and the gesture engine.
public enum VideoReplay {
    public static func run(url: URL, config: GestureConfig = GestureConfig(), mirror: Bool = true) throws -> ReplaySummary {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let semaphore = DispatchSemaphore(value: 0)
        var track: AVAssetTrack?
        Task.detached {
            track = try? await asset.loadTracks(withMediaType: .video).first
            semaphore.signal()
        }
        semaphore.wait()
        guard let track else { throw CocoaError(.fileReadCorruptFile) }
        let output = AVAssetReaderTrackOutput(
            track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        let pipeline = TrackingPipeline(config: config)
        pipeline.mirror = mirror
        pipeline.engine.handPreference = .any
        var summary = ReplaySummary()
        var trackerTotal = 0.0
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            let result = pipeline.process(buffer, timestamp: t, suppressed: false)
            summary.frames += 1
            if !result.hands.isEmpty { summary.framesWithHand += 1 }
            summary.lighting[result.lighting.rawValue, default: 0] += 1
            trackerTotal += result.trackerMilliseconds
            result.output.events.forEach { summary.count($0) }
        }
        summary.meanTrackerMs = summary.frames > 0 ? trackerTotal / Double(summary.frames) : 0
        return summary
    }
}
