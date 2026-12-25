// The app talks to Anthropic's Messages API directly.
import Foundation

/// One step Claude asked for. `arguments` is JSON and may still be arriving.
struct ClaudeStep { var id = ""; var name = ""; var arguments = ""; var done = false }

/// What a line of a streamed answer adds. Steps are counted without the
/// thinking and text between them.
enum ClaudePiece {
    case text(String)
    case step(id: String, name: String)
    case arguments(Int, String)
    case stop(String)
}

/// The shape of requests to api.anthropic.com and of what comes back. No
/// network of its own, so all of it is tested offline.
enum ClaudeWire {
    static func request(_ path: String, key: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/" + path)!, timeoutInterval: timeout)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return request
    }
    /// Sorted, because instructions are only cached while every byte stays the same.
    static func data(_ body: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: body, options: .sortedKeys) }

    static func photo(_ jpeg: Data, words: String) -> [String: Any] {
        ["role": "user", "content": [
            ["type": "text", "text": words],
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
        ] as [[String: Any]]]
    }

    /// Claude's steps and what came of them. Every step needs a result, even one
    /// that never fully arrived, or every later request is turned down.
    static func turn(said: String, steps: [ClaudeStep], results: [String: (ok: Bool, note: String)]) -> [[String: Any]] {
        let words: [[String: Any]] = said.isEmpty ? [] : [["type": "text", "text": said]]
        return [
            ["role": "assistant", "content": words + steps.map { step -> [String: Any] in
                ["type": "tool_use", "id": step.id, "name": step.name, "input": (try? JSONSerialization.jsonObject(with: Data(step.arguments.utf8))) as? [String: Any] ?? [:]]
            }],
            ["role": "user", "content": steps.map { step -> [String: Any] in
                let result = results[step.id] ?? (false, "failed. It wasn't done.")
                var block: [String: Any] = ["type": "tool_result", "tool_use_id": step.id, "content": result.note]
                if !result.ok { block["is_error"] = true }
                return block
            }],
        ]
    }

    /// Neighbours with the same role become one message.
    static func joined(_ messages: [[String: Any]]) -> [[String: Any]] {
        func blocks(_ message: [String: Any]) -> [[String: Any]] {
            if let text = message["content"] as? String { return [["type": "text", "text": text]] }
            return message["content"] as? [[String: Any]] ?? []
        }
        var out = [[String: Any]]()
        for message in messages {
            if let last = out.last, last["role"] as? String == message["role"] as? String {
                out[out.count - 1]["content"] = blocks(last) + blocks(message)
            } else { out.append(message) }
        }
        return out
    }
    private static func begins(_ message: [String: Any]) -> Bool { message["role"] as? String == "user" && message["content"] is String }
    /// Old requests go first, and a result never without its step.
    static func trimmed(_ history: [[String: Any]]) -> [[String: Any]] {
        let starts = history.indices.filter { begins(history[$0]) }
        guard let start = starts.first(where: { $0 >= history.count - 90 }) ?? starts.last else { return [] }
        return Array(history[start...])
    }
    /// Everything before a request that Claude refused.
    static func without(_ request: String, in history: [[String: Any]]) -> [[String: Any]] {
        guard let start = history.lastIndex(where: { begins($0) && $0["content"] as? String == request }) else { return history }
        return Array(history[..<start])
    }

    /// The first step in a whole answer, for the one-tap test.
    static func step(in data: Data) -> (name: String, input: [String: Any])? {
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let call = (answer?["content"] as? [[String: Any]])?.first(where: { $0["type"] as? String == "tool_use" }),
              let name = call["name"] as? String, let input = call["input"] as? [String: Any] else { return nil }
        return (name, input)
    }

    /// What is wrong with a pasted key, before it goes anywhere.
    static func wrong(key: String) -> String? {
        if ["sk-ant-oat", "sk-ant-ort"].contains(where: key.hasPrefix) { return "That is a Claude login, not an API key. Create a key in the Claude Console." }
        if key.hasPrefix("sk-ant-admin") { return "That is an admin key. Create a normal API key in the Claude Console." }
        guard key.hasPrefix("sk-ant-"), key.utf8.count < 400, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            return "Copy an API key from the Claude Console first. It starts with sk-ant-."
        }
        return nil
    }

    /// Dollars for a million tokens: new input, input written to the cache, input
    /// read from it, and output. From Anthropic's price list on December 25, 2026.
    /// Haiku costs more above 100,000 tokens, which a call never reaches.
    static func price(_ model: String) -> (input: Double, written: Double, read: Double, output: Double) {
        if model.hasPrefix("claude-haiku") { return (0.10, 0.125, 0.01, 0.50) }
        if model.hasPrefix("claude-opus") { return (4, 5, 0.20, 20) }
        return (2, 2.50, 0.10, 10)
    }
}

extension RouterSetup {
    /// The chosen model, counting the way its owner said.
    var fitted: RouterModel {
        var hands = hands
        hands.pixels = tuning.pixels ?? hands.pixels
        return hands
    }
    /// A whole request, the same for a call and for the one-tap test.
    func body(_ messages: [[String: Any]], hands: RouterModel, folds: Bool) -> [String: Any] {
        if hands.service == .openRouter { return RouterWire.body(messages, setup: self, hands: hands, folds: folds) }
        var body = options(for: hands)
        // The tools come before the instructions, so this caches both.
        body["system"] = [["type": "text", "text": manual(hands, folds: folds), "cache_control": ["type": "ephemeral"]] as [String: Any]]
        body["messages"] = ClaudeWire.joined(messages)
        body["tools"] = PhoneMove.tools(pixels: hands.pixels).map { tool -> [String: Any] in
            ["name": tool["name"]!, "description": tool["description"]!, "input_schema": tool["parameters"]!]
        }
        return body
    }
    func manual(_ hands: RouterModel, folds: Bool) -> String {
        let more = tuning.words?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return PhoneMove.manual(pixels: hands.pixels, folds: folds) + (more.isEmpty ? "" : "\nThe owner added: " + more)
    }
}

/// Reads one streamed answer, line by line, and adds up what it costs.
struct ClaudeReader: StreamReader {
    private let price: (input: Double, written: Double, read: Double, output: Double)
    private var places = [Int: Int](), steps = 0
    private var input = 0.0, output = 0.0
    private(set) var ended = false
    var dollars: Double { input + output }
    init(model: String) { price = ClaudeWire.price(model) }

    mutating func pieces(_ line: String) throws -> [ClaudePiece] { try read(line).map { [$0] } ?? [] }
    mutating func read(_ line: String) throws -> ClaudePiece? {
        guard line.hasPrefix("data:"), let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any] else { return nil }
        let index = event["index"] as? Int ?? 0
        switch event["type"] as? String {
        case "message_start":
            count((event["message"] as? [String: Any])?["usage"] as? [String: Any])
        case "content_block_start":
            guard let block = event["content_block"] as? [String: Any], block["type"] as? String == "tool_use",
                  let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
            places[index] = steps
            steps += 1
            return .step(id: id, name: name)
        case "content_block_delta":
            let delta = event["delta"] as? [String: Any]
            if let text = delta?["text"] as? String { return .text(text) }
            if let more = delta?["partial_json"] as? String, let place = places[index] { return .arguments(place, more) }
        case "message_delta":
            count(event["usage"] as? [String: Any])
            guard let why = (event["delta"] as? [String: Any])?["stop_reason"] as? String else { return nil }
            if why == "refusal" { throw ClaudeTrouble(status: 200, type: why) }
            return .stop(why)
        case "message_stop": ended = true
        case "error":
            let type = (event["error"] as? [String: Any])?["type"] as? String ?? ""
            throw ClaudeTrouble(status: ["overloaded_error": 529, "rate_limit_error": 429][type] ?? 500, type: type)
        default: break
        }
        return nil
    }
    /// Each report is the total so far.
    private mutating func count(_ usage: [String: Any]?) {
        guard let usage else { return }
        func tokens(_ name: String) -> Double? { (usage[name] as? NSNumber)?.doubleValue }
        if let fresh = tokens("input_tokens") {
            input = (fresh * price.input + (tokens("cache_creation_input_tokens") ?? 0) * price.written + (tokens("cache_read_input_tokens") ?? 0) * price.read) / 1_000_000
        }
        if let out = tokens("output_tokens") { output = out * price.output / 1_000_000 }
    }
}

/// Why Claude, or a model at OpenRouter, didn't answer. Its own words are only for the one-tap test.
struct ClaudeTrouble: Error {
    let status: Int
    var service = RouterService.claude
    var type = "", code = "", said = ""
    var wait: Double?
    init(status: Int, type: String, service: RouterService = .claude) { self.status = status; self.type = type; self.service = service }
    init(status: Int, body: Data, wait: String? = nil, service: RouterService = .claude) {
        self.status = status
        self.service = service
        self.wait = wait.flatMap(Double.init)
        let error = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? [String: Any]
        type = error?["type"] as? String ?? ""
        said = error?["message"] as? String ?? ""
        code = (error?["details"] as? [String: Any])?["error_code"] as? String ?? ""
        if service == .openRouter {
            let about = error?["metadata"] as? [String: Any]
            type = about?["error_type"] as? String ?? ""
            code = about?["limit_source"] as? String ?? ""
        }
    }
    var declined: Bool { type == "refusal" }
    private var capped: Bool { service == .claude ? code == "enforced_spend_limit_reached" : status == 403 && !code.isEmpty }
    /// Only a new key helps.
    var account: Bool { status == 401 }
    /// Worth asking again in a moment.
    var again: Bool { !declined && !capped && (status == 408 || status == 429 || status >= 500) && (wait ?? 0) <= 20 }
    func pause(_ tries: Int) -> Double { max(wait ?? 0, min(0.3 * pow(2, Double(tries - 1)), 8)) }

    var message: String {
        if service == .openRouter { return routed }
        if declined { return "Claude declined that request." }
        if capped { return "Your Claude spending limit is reached. Raise it in the Claude Console." }
        switch status {
        case 400: return "Claude turned down the request. Reset the settings under Your AI, Advanced, and check your spending limit in the Claude Console."
        case 401: return "Claude didn’t accept the saved key. Connect it again."
        case 402: return "Your Claude API credit has run out. Add some in the Claude Console."
        case 403: return "This key isn’t allowed to use the model."
        case 404: return "Claude has no model with that name for this key."
        case 413: return "The request was too large. Pick a smaller picture under Your AI, Advanced."
        case 429: return "Claude is limiting how fast this key can be used. Wait a minute and try again."
        case 529: return "Claude is overloaded right now. Try again in a minute."
        default: return "Claude couldn’t do that step."
        }
    }
    private var routed: String {
        if declined { return "The model declined that request." }
        if capped { return "Your OpenRouter spending limit is reached. Raise it on openrouter.ai." }
        switch status {
        case 400: return "The model turned down the request. Reset the settings under Your AI, Advanced, or pick another model."
        case 401: return "OpenRouter didn’t accept the saved sign-in. Connect it again."
        case 402: return "Your OpenRouter credit has run out. Add some on openrouter.ai."
        case 403: return "Your OpenRouter account isn’t allowed to use this model."
        case 404: return "OpenRouter has no provider for this model that keeps your screen private. Pick another model."
        case 413: return "The request was too large. Pick a smaller picture under Your AI, Advanced."
        case 429: return "This model is busy right now. Wait a minute or pick another."
        default: return "OpenRouter couldn’t do that step."
        }
    }
}
