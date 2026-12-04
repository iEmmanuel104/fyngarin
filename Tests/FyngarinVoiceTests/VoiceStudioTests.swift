import Foundation
import XCTest

@testable import FyngarinVoice

/// Serves canned responses for VoiceStudio requests.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let (status, body) = handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Deliver in odd-sized pieces to exercise reassembly.
        var offset = 0
        while offset < body.count {
            let end = min(offset + 777, body.count)
            client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class VoiceStudioTests: XCTestCase {
    private func makeClient(url: String = "http://127.0.0.1:3900", key: String? = nil) -> VoiceStudioClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return VoiceStudioClient(baseURL: URL(string: url)!, apiKey: key, session: URLSession(configuration: config))
    }

    override func tearDown() {
        StubProtocol.handler = nil
        StubProtocol.lastRequest = nil
    }

    // MARK: Discovery and lists

    func testDiscoveryDecodes() async {
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/.well-known/voicestudio-speech")
            // Trimmed from a real VoiceStudio 0.5.7 response.
            return (
                200,
                Data(
                    #"{"schema":"voicestudio.speech-capabilities","protocol":"voicestudio.speech.v1","protocol_version":"1.0","service":"VoiceStudio","service_version":"0.5.7","local_first":true,"features":{"streaming_transcription":true,"partial_transcripts":true,"native_dictation_control":false}}"#
                        .utf8)
            )
        }
        let info = await makeClient().discover()
        XCTAssertEqual(info?.protocolName, "voicestudio.speech.v1")
        XCTAssertEqual(info?.version, "0.5.7")
        XCTAssertEqual(info?.features["native_dictation_control"], false)
        XCTAssertEqual(info?.features["streaming_transcription"], true)
    }

    func testDiscoveryRejectsOtherServers() async {
        StubProtocol.handler = { _ in (200, Data(#"{"hello":"world"}"#.utf8)) }
        let info = await makeClient().discover()
        XCTAssertNil(info)
    }

    func testDiscoveryNilWhenDown() async {
        StubProtocol.handler = nil
        let info = await makeClient().discover()
        XCTAssertNil(info)
    }

    func testVoicesAcceptSeveralShapes() {
        let wrapped = Data(
            #"{"voices":[{"voice_id":"alloy","name":"Alloy","type":"openai_alias","id":"alloy"},{"voice_id":"demo0001","name":"Demo Voice","type":"profile"},{"id":"v2","name":"Ben"},{"voice_id":"demo0001","name":"dup"}]}"#
                .utf8)
        let voices = VoiceStudioVoice.decodeList(wrapped)
        XCTAssertEqual(voices.map(\.id), ["alloy", "demo0001", "v2"])
        XCTAssertEqual(voices.filter(\.isProfile).map(\.name), ["Demo Voice", "Ben"])
        let bare = Data(#"[{"id":"x"}]"#.utf8)
        XCTAssertEqual(VoiceStudioVoice.decodeList(bare), [VoiceStudioVoice(id: "x", name: "x")])
        XCTAssertEqual(VoiceStudioVoice.decodeList(Data("nope".utf8)), [])
    }

    func testSetupErrorsAreRecognized() {
        // Real responses: 403 licence not accepted, 409 no speech-to-text model installed.
        XCTAssertTrue(VoiceStudioError.server(403, "Licence not accepted").needsSetupInVoiceStudio)
        XCTAssertTrue(VoiceStudioError.server(409, "No speech-to-text model is installed").needsSetupInVoiceStudio)
        XCTAssertFalse(VoiceStudioError.server(500, "boom").needsSetupInVoiceStudio)
        XCTAssertFalse(VoiceStudioError.timeout.needsSetupInVoiceStudio)
    }

    func testErrorMessages() {
        XCTAssertEqual(VoiceStudioError.message(in: Data(#"{"error":{"message":"no engine","type":"x"}}"#.utf8)), "no engine")
        XCTAssertEqual(VoiceStudioError.message(in: Data(#"{"detail":"model_not_active"}"#.utf8)), "model_not_active")
        XCTAssertEqual(VoiceStudioError.message(in: Data()), "no details")
    }

    // MARK: Speech

    func testSpeechStreamDeliversAllBytes() async throws {
        let pcm = Data((0..<10_001).map { UInt8($0 % 251) })
        StubProtocol.handler = { request in
            let body = try! JSONSerialization.jsonObject(with: request.bodyStreamData() ?? Data()) as! [String: Any]
            XCTAssertEqual(body["response_format"] as? String, "pcm")
            XCTAssertEqual(body["stream_format"] as? String, "audio")
            XCTAssertEqual(body["voice"] as? String, "ada")
            return (200, pcm)
        }
        var received = Data()
        for try await chunk in makeClient().speechStream(text: "Hello.", voice: "ada") { received.append(chunk) }
        XCTAssertEqual(received, pcm)
    }

    func testSpeechStreamSurfacesServerError() async {
        StubProtocol.handler = { _ in (400, Data(#"{"error":{"message":"no voice engine installed"}}"#.utf8)) }
        do {
            for try await _ in makeClient().speechStream(text: "Hi", voice: nil) {}
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceStudioError, .server(400, "no voice engine installed"))
        }
    }

    func testSpeakerFailsFastWhenNoAudio() async {
        StubProtocol.handler = { _ in (500, Data(#"{"detail":"boom"}"#.utf8)) }
        let speaker = VoiceStudioSpeaker(client: makeClient())
        do {
            try await speaker.speak("Hi", voice: nil, firstAudioTimeout: 2)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? VoiceStudioError, .server(500, "boom"))
        }
    }

    func testPCMReassemblyAcrossOddChunks() {
        var reassembler = PCM16Reassembler()
        // Samples: 0x0100 (256), 0xFF7F (32767), 0x0080 (-32768)
        let bytes: [UInt8] = [0x00, 0x01, 0xFF, 0x7F, 0x00, 0x80]
        var out: [Float] = []
        out += reassembler.samples(from: Data(bytes[0..<3]))
        XCTAssertTrue(reassembler.hasLeftover)
        out += reassembler.samples(from: Data(bytes[3..<6]))
        XCTAssertFalse(reassembler.hasLeftover)
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0], 256 / 32768, accuracy: 1e-6)
        XCTAssertEqual(out[1], 32767 / 32768, accuracy: 1e-6)
        XCTAssertEqual(out[2], -1, accuracy: 1e-6)
    }

    // MARK: Transcription

    func testStreamMessages() {
        XCTAssertEqual(VoiceStudioStreamMessage.parse(#"{"type":"session.started","protocol":"voicestudio.speech.v1"}"#), .started)
        XCTAssertEqual(VoiceStudioStreamMessage.parse(#"{"type":"partial","text":"open saf"}"#), .partial("open saf"))
        XCTAssertEqual(
            VoiceStudioStreamMessage.parse(#"{"type":"final","final_kind":"utterance","text":"Open Safari."}"#), .utterance("Open Safari."))
        XCTAssertEqual(
            VoiceStudioStreamMessage.parse(#"{"type":"final","final_kind":"summary","text":"Open Safari."}"#), .summary("Open Safari."))
        XCTAssertEqual(VoiceStudioStreamMessage.parse(#"{"type":"final","text":"Done."}"#), .summary("Done."))
        XCTAssertEqual(VoiceStudioStreamMessage.parse(#"{"type":"error","message":"no ASR engine"}"#), .error("no ASR engine"))
        XCTAssertEqual(VoiceStudioStreamMessage.parse("not json"), .other)
    }

    func testTranscriberAccumulatesText() async throws {
        let transcriber = makeClient().makeTranscriber()
        var seen: [String] = []
        let lock = NSLock()
        transcriber.onText = { text in lock.withLock { seen.append(text) } }
        transcriber.handle(.partial("open"))
        transcriber.handle(.utterance("Open Safari."))
        transcriber.handle(.partial("and new"))
        XCTAssertEqual(transcriber.currentText, "Open Safari. and new")
        transcriber.handle(.summary("Open Safari and new tab."))
        let text = try await transcriber.finish(timeout: 1)
        XCTAssertEqual(text, "Open Safari and new tab.")
        XCTAssertEqual(lock.withLock { seen.first }, "open")
    }

    func testStreamingURL() {
        XCTAssertEqual(
            makeClient().streamingTranscriptionURL().absoluteString, "ws://127.0.0.1:3900/v1/audio/transcriptions/stream?pcm=1&sr=16000")
        XCTAssertEqual(
            makeClient(url: "https://gpu.example.ts.net").streamingTranscriptionURL().absoluteString,
            "wss://gpu.example.ts.net/v1/audio/transcriptions/stream?pcm=1&sr=16000")
    }

    // MARK: Credentials

    func testKeyOnlyOverHTTPSOrLoopback() {
        XCTAssertTrue(VoiceStudioClient.mayAttachKey(to: URL(string: "http://127.0.0.1:3900")!))
        XCTAssertTrue(VoiceStudioClient.mayAttachKey(to: URL(string: "http://localhost:3900")!))
        XCTAssertTrue(VoiceStudioClient.mayAttachKey(to: URL(string: "https://box.example.com")!))
        XCTAssertFalse(VoiceStudioClient.mayAttachKey(to: URL(string: "http://192.168.1.20:3900")!))
        XCTAssertFalse(VoiceStudioClient.mayAttachKey(to: URL(string: "http://box.local:3900")!))
        XCTAssertTrue(VoiceStudioClient.mayAttachKey(to: URL(string: "http://[::1]:3900")!))
        XCTAssertTrue(VoiceStudioClient.mayAttachKey(to: URL(string: "http://127.0.0.2:3900")!))
        // Hostnames that only look like loopback must not receive the key over plain http.
        for lookalike in ["http://127.evil.example:3900", "http://127.0.0.1.nip.io:3900", "http://localhost.evil.example"] {
            XCTAssertFalse(VoiceStudioClient.mayAttachKey(to: URL(string: lookalike)!), lookalike)
        }
    }

    func testKeyNotSentOverPlainLAN() async {
        StubProtocol.handler = { _ in (200, Data(#"{"protocol":"voicestudio.speech.v1"}"#.utf8)) }
        _ = await makeClient(url: "http://192.168.1.20:3900", key: "secret").discover()
        XCTAssertNil(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        _ = await makeClient(url: "https://box.example.com", key: "secret").discover()
        XCTAssertEqual(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }
}

extension URLRequest {
    /// URLProtocol sees the body as a stream; read it back.
    func bodyStreamData() -> Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
