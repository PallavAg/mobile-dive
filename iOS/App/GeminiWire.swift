import Foundation

/// Messages of the Live API's WebSocket, BidiGenerateContent v1beta.
/// https://ai.google.dev/api/live
enum GeminiWire {
    /// The first one that has room. Each model has a quota of its own.
    static let models = ["gemini-4-live", "gemini-live-1"]
    /// The documented way to sign in is the key in the address. Never log it.
    static func address(_ key: String) -> URL? {
        var url = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        url?.queryItems = [URLQueryItem(name: "key", value: key)]
        return url?.url
    }

    // MARK: To Gemini
    static func setup(_ instructions: String, model: String = models[0]) -> [String: Any] {
        ["setup": [
            "model": "models/" + model,
            // Without a thinking level tools may block, which keeps steps in order.
            "generationConfig": ["responseModalities": ["AUDIO"], "mediaResolution": "MEDIA_RESOLUTION_HIGH"] as [String: Any],
            "systemInstruction": ["parts": [["text": instructions]]],
            "tools": [["functionDeclarations": PhoneMove.tools(pixels: false, chains: true, live: true).map { tool in
                // It waits for each result, so it never plans the next step on an old picture.
                tool.filter { $0.key != "type" }.merging(["behavior": "BLOCKING"]) { $1 }
            }]],
            // How long a pause ends the owner's sentence. Google's own is about 800.
            "realtimeInputConfig": ["automaticActivityDetection": ["silenceDurationMs": 500]],
            "outputAudioTranscription": [String: Any](), "inputAudioTranscription": [String: Any](),
            // Sharing the screen ends after two minutes without this.
            "contextWindowCompression": ["slidingWindow": [String: Any]()]
        ] as [String: Any]]
    }
    static func picture(_ jpeg: Data) -> [String: Any] {
        ["realtimeInput": ["video": ["data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"]]]
    }
    static func sound(_ pcm: Data) -> [String: Any] {
        ["realtimeInput": ["audio": ["data": pcm.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]]]
    }
    static func text(_ words: String) -> [String: Any] { ["realtimeInput": ["text": words]] }
    /// With the picture inside the last result. Sent beside it, on the video
    /// stream, Gemini may plan the next step before it has seen it.
    static func results(_ all: [(call: Call, response: [String: Any])], picture: Data? = nil) -> [String: Any] {
        var list = all.map { ["id": $0.call.id, "name": $0.call.name, "response": $0.response] as [String: Any] }
        if let picture, !list.isEmpty {
            list[list.count - 1]["parts"] = [["inlineData": ["mimeType": "image/jpeg", "data": picture.base64EncodedString()]]]
        }
        return ["toolResponse": ["functionResponses": list]]
    }

    // MARK: From Gemini
    struct Call {
        let id: String, name: String, args: [String: Any]
        var arguments: String { String(decoding: (try? JSONSerialization.data(withJSONObject: args)) ?? Data(), as: UTF8.self) }
    }
    enum Event {
        case ready
        case words(String)
        /// What the owner said.
        case heard(String)
        case turnOver
        case calls([Call])
        case cancel([String])
        case leaving
    }
    /// One message can carry several things. The voice itself isn't used.
    static func events(_ data: Data) -> [Event] {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var all = [Event]()
        if body["setupComplete"] != nil { all.append(.ready) }
        if let content = body["serverContent"] as? [String: Any] {
            if let text = (content["outputTranscription"] as? [String: Any])?["text"] as? String, !text.isEmpty { all.append(.words(text)) }
            if let text = (content["inputTranscription"] as? [String: Any])?["text"] as? String, !text.isEmpty { all.append(.heard(text)) }
            if content["turnComplete"] as? Bool == true || content["interrupted"] as? Bool == true { all.append(.turnOver) }
        }
        if let calls = (body["toolCall"] as? [String: Any])?["functionCalls"] as? [[String: Any]] {
            all.append(.calls(calls.compactMap {
                guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
                return Call(id: id, name: name, args: $0["args"] as? [String: Any] ?? [:])
            }))
        }
        if let ids = (body["toolCallCancellation"] as? [String: Any])?["ids"] as? [String] { all.append(.cancel(ids)) }
        if body["goAway"] != nil { all.append(.leaving) }
        return all
    }
}

/// Only what the call needs, so that tests can use a server on this Mac.
protocol GeminiSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close()
    /// Why the server closed: its code, and what Mobile Dive makes of it.
    var ending: GeminiEnding { get }
}
final class GeminiWebSocket: GeminiSocket {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    init(_ url: URL) {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 24
        session = URLSession(configuration: settings)
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = 8 << 20
        task.resume()
    }
    func send(_ text: String) async throws { try await task.send(.string(text)) }
    func receive() async throws -> Data {
        switch try await task.receive() {
        case .data(let data): return data
        case .string(let text): return Data(text.utf8)
        @unknown default: return Data()
        }
    }
    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }
    var ending: GeminiEnding {
        GeminiEnding(code: task.closeCode.rawValue, reason: task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
}

/// How Gemini closed a call: the socket's code, and what Mobile Dive makes of
/// the reason that came with it.
struct GeminiEnding: Equatable, Sendable {
    enum Kind: String, Sendable { case key, quota, other }
    var code = 0
    var kind = Kind.other
    init(code: Int = 0, reason: String = "") {
        self.code = code
        let words = reason.lowercased()
        if words.contains("api key") || words.contains("permission") || words.contains("unauthenticated") { kind = .key }
        else if words.contains("quota") || words.contains("billing") || words.contains("resource_exhausted") || words.contains("credits") { kind = .quota }
    }
    /// Fixed words and a number. Google's text can quote the request.
    var note: String { "gemini closed \(code) \(kind.rawValue)" }
    var fault: FlightFault {
        switch kind {
        case .key: FlightFault.account("Google didn’t accept the saved key. Connect it again.", at: "Gemini").traced(note)
        case .quota: FlightFault.service("Your Gemini API key has no quota or credit left.", by: "Gemini").traced(note)
        case .other: FlightFault.service("The connection to Google didn’t open or was lost.", by: "Gemini").traced(note)
        }
    }
}
