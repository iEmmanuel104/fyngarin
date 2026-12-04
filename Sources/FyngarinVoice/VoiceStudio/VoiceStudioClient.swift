import Foundation
import FyngarinCore

/// Talks to a separately installed VoiceStudio (github.com/debpalash/VoiceStudio) over its local API.
///
/// VoiceStudio is AGPL-3.0; Fyngarin is MIT. Fyngarin never bundles or links VoiceStudio code —
/// it only calls the documented HTTP/WebSocket API of the app the user installed.
/// Loopback (127.0.0.1 / ::1 / localhost) needs no credential.
public final class VoiceStudioClient: @unchecked Sendable {
    public static let defaultURL = URL(string: "http://127.0.0.1:3900")!
    public static let bundleIdentifier = "com.voicestudio.desktop"
    public static let keychainAccount = "voicestudio-api-key"
    /// VoiceStudio's raw PCM speech output: 24 kHz, mono, 16-bit little-endian.
    public static let speechSampleRate: Double = 24_000

    public let baseURL: URL
    private let apiKey: String?
    private let session: URLSession

    public init(baseURL: URL = VoiceStudioClient.defaultURL, apiKey: String? = nil, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey?.isEmpty == false ? apiKey : nil
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: Credentials

    /// Only the literal name "localhost", an IPv4 address in 127.0.0.0/8, or ::1. Hostnames such as
    /// "127.evil.example" are not loopback, so the address is parsed rather than prefix-matched.
    public static func isLoopback(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased() else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 { return UInt32(bigEndian: v4.s_addr) >> 24 == 127 }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            return withUnsafeBytes(of: &v6) { bytes in bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1 }
        }
        return false
    }

    /// A bearer key is only ever sent over HTTPS, or to this Mac itself (same rule as VoiceStudio).
    public static func mayAttachKey(to url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || scheme == "wss" || isLoopback(url)
    }

    func authorize(_ request: inout URLRequest) {
        guard let apiKey, let url = request.url, Self.mayAttachKey(to: url) else { return }
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }

    func url(_ path: String) -> URL {
        baseURL.appendingPathComponent(path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }

    // MARK: Discovery

    /// Fast reachability check (default 1 s). Never throws.
    public func discover(timeout: TimeInterval = 1) async -> VoiceStudioDiscovery? {
        var request = URLRequest(url: url("/.well-known/voicestudio-speech"), timeoutInterval: timeout)
        authorize(&request)
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        return VoiceStudioDiscovery.decode(data)
    }

    public func voices() async throws -> [VoiceStudioVoice] {
        var request = URLRequest(url: url("/v1/audio/voices"), timeoutInterval: 5)
        authorize(&request)
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        return VoiceStudioVoice.decodeList(data)
    }

    public func models() async throws -> [String] {
        var request = URLRequest(url: url("/v1/models"), timeoutInterval: 5)
        authorize(&request)
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        struct List: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        return (try? JSONDecoder().decode(List.self, from: data))?.data.map(\.id) ?? []
    }

    // MARK: Speech (TTS)

    func speechRequest(text: String, voice: String?, format: String, stream: Bool) throws -> URLRequest {
        var request = URLRequest(url: url("/v1/audio/speech"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        var body: [String: Any] = [
            "model": "tts-1",  // = VoiceStudio's active voice engine
            "input": text,
            "voice": voice?.isEmpty == false ? voice! : "default",
            "response_format": format,
        ]
        if stream { body["stream_format"] = "audio" }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Streams raw PCM (24 kHz mono Int16 LE) as VoiceStudio synthesizes it, sentence by sentence.
    public func speechStream(text: String, voice: String?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try speechRequest(text: text, voice: voice, format: "pcm", stream: true)
                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        var body = Data()
                        for try await byte in bytes { body.append(byte); if body.count > 16_384 { break } }
                        throw VoiceStudioError.server(http.statusCode, VoiceStudioError.message(in: body))
                    }
                    var chunk = Data()
                    chunk.reserveCapacity(4800)
                    for try await byte in bytes {
                        chunk.append(byte)
                        if chunk.count >= 4800 {  // 100 ms of audio
                            continuation.yield(chunk)
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !chunk.isEmpty { continuation.yield(chunk) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Renders speech to a complete file (wav), for tests.
    public func speech(text: String, voice: String?, format: String = "wav") async throws -> Data {
        let request = try speechRequest(text: text, voice: voice, format: format, stream: false)
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        return data
    }

    // MARK: Transcription (STT)

    /// Transcribes an audio file with VoiceStudio's active speech-recognition engine.
    public func transcribe(fileURL: URL, language: String? = nil) async throws -> String {
        let boundary = "fyngarin-\(UUID().uuidString)"
        var request = URLRequest(url: url("/v1/audio/transcriptions"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", "whisper-1")
        field("response_format", "json")
        if let language { field("language", language) }
        body.append(
            Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.\(fileURL.pathExtension)\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(try Data(contentsOf: fileURL))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self, from: data).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// WebSocket URL for live transcription of 16 kHz mono Int16 PCM.
    public func streamingTranscriptionURL(sampleRate: Int = 16_000) -> URL {
        var components = URLComponents(url: url("/v1/audio/transcriptions/stream"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme?.lowercased() == "https" ? "wss" : "ws"
        components.queryItems = [URLQueryItem(name: "pcm", value: "1"), URLQueryItem(name: "sr", value: String(sampleRate))]
        return components.url!
    }

    public func makeTranscriber() -> VoiceStudioTranscriber {
        var request = URLRequest(url: streamingTranscriptionURL(), timeoutInterval: 30)
        authorize(&request)
        return VoiceStudioTranscriber(request: request, session: session)
    }

    // MARK: Errors

    static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw VoiceStudioError.notRunning }
        guard http.statusCode == 200 else { throw VoiceStudioError.server(http.statusCode, VoiceStudioError.message(in: data)) }
    }
}

public enum VoiceStudioError: Error, LocalizedError, Equatable {
    case notRunning
    case server(Int, String)
    case timeout
    case noAudio

    public var errorDescription: String? {
        switch self {
        case .notRunning: return "VoiceStudio isn't running."
        case .server(let code, let message): return "VoiceStudio error \(code): \(message)"
        case .timeout: return "VoiceStudio took too long to respond."
        case .noAudio: return "VoiceStudio returned no audio."
        }
    }

    /// True when VoiceStudio needs a one-time step in its own window (accept a model licence, download a model).
    public var needsSetupInVoiceStudio: Bool {
        if case .server(let code, _) = self { return code == 403 || code == 409 }
        return false
    }

    /// Reads OpenAI-shaped `{"error":{"message"}}` or VoiceStudio's `{"detail": …}`.
    static func message(in data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let detail = json["detail"] as? String { return detail }
            if let detail = json["detail"] { return String(describing: detail) }
        }
        let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "no details" : text
    }
}

/// `/.well-known/voicestudio-speech`. Decoded leniently: only `protocol` is relied on.
public struct VoiceStudioDiscovery: Equatable, Sendable {
    public var protocolName: String
    public var version: String?
    public var features: [String: Bool]

    static func decode(_ data: Data) -> VoiceStudioDiscovery? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let proto = (json["protocol"] as? String) ?? (json["schema"] as? String) ?? ""
        guard proto.hasPrefix("voicestudio.speech") || json["features"] != nil || json["endpoints"] != nil else { return nil }
        let version =
            (json["service_version"] as? String) ?? (json["version"] as? String) ?? (json["app_version"] as? String)
        var features: [String: Bool] = [:]
        for (key, value) in (json["features"] as? [String: Any]) ?? [:] {
            if let flag = value as? Bool { features[key] = flag }
        }
        return VoiceStudioDiscovery(protocolName: proto, version: version, features: features)
    }
}

public struct VoiceStudioVoice: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// "profile" for a saved/cloned/designed voice, "openai_alias" for OpenAI names that map to the engine default.
    public var kind: String

    public init(id: String, name: String, kind: String = "profile") {
        self.id = id
        self.name = name
        self.kind = kind
    }

    public var isProfile: Bool { kind != "openai_alias" }

    /// Accepts `{"voices":[…]}`, `{"data":[…]}` or a bare array; each item has `voice_id`/`id` and `name`.
    static func decodeList(_ data: Data) -> [VoiceStudioVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [Any]
        if let array = json as? [Any] {
            items = array
        } else if let dict = json as? [String: Any] {
            items = (dict["voices"] as? [Any]) ?? (dict["data"] as? [Any]) ?? []
        } else {
            items = []
        }
        var seen = Set<String>()
        return items.compactMap { item in
            guard let dict = item as? [String: Any],
                let id = (dict["voice_id"] as? String) ?? (dict["id"] as? String), !id.isEmpty, seen.insert(id).inserted
            else { return nil }
            return VoiceStudioVoice(id: id, name: (dict["name"] as? String) ?? id, kind: (dict["type"] as? String) ?? "profile")
        }
    }
}
