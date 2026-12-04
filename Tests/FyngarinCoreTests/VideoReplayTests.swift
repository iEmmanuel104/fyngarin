import CoreVideo
import XCTest

@testable import FyngarinCore

final class VideoReplayTests: XCTestCase {
    /// Records a short synthetic clip with the real writer, then replays it through the real pipeline.
    func testRecordThenReplayBlankClipProducesNoEvents() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fyngarin-clip-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = ClipRecorder()
        try recorder.start(url: url, width: 640, height: 360)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary,
            &buffer)
        let frame = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddress(frame), 90, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        for i in 0..<45 {
            recorder.append(frame, at: Double(i) / 30)
            // Real camera cadence (30 fps): the recorder drops frames while the encoder is busy, by design,
            // and CI virtual Macs have a slow software encoder.
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        let written = await recorder.stop()
        XCTAssertEqual(written, url)

        let summary = try VideoReplay.run(url: url)
        XCTAssertGreaterThan(summary.frames, 30, "most frames should be written and read back")
        XCTAssertEqual(summary.framesWithHand, 0)
        XCTAssertEqual(summary.clicks + summary.rightClicks + summary.drags + summary.scrolls, 0, "an empty scene must never click")
        XCTAssertGreaterThan(summary.meanTrackerMs, 0)
    }

    func testSummaryIsJSONForTheReplayScript() throws {
        var s = ReplaySummary()
        s.count(.click(.zero))
        s.count(.gesture(.swipeLeft, .zero))
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        XCTAssertTrue(json.contains("\"clicks\":1"))
        XCTAssertTrue(json.contains("\"swipes\":1"))
    }
}
