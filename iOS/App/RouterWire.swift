// OpenRouter as an optional choice.
import CryptoKit
import Foundation

/// Reads a streamed answer, whoever sends it.
protocol StreamReader {
    var dollars: Double { get }
    /// The answer is whole, not cut off.
    var ended: Bool { get }
    mutating func pieces(_ line: String) throws -> [ClaudePiece]
}

/// The shape of requests to openrouter.ai and of what comes back. A call keeps
/// its history the way Claude wants it, and this translates it at the door.
enum RouterWire {
    static let base = "https://openrouter.ai/api/v1/"
    static func request(_ path: String, key: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: base + path)!, timeoutInterval: timeout)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }
    static func body(_ messages: [[String: Any]], setup: RouterSetup, hands: RouterModel, folds: Bool) -> [String: Any] {
        var body = setup.options(for: hands)
        body["messages"] = [["role": "system", "content": setup.manual(hands, folds: folds)]] + self.messages(messages)
        body["tools"] = PhoneMove.tools(pixels: hands.pixels, chains: hands.chains == true).map { tool -> [String: Any] in
            ["type": "function", "function": tool.filter { $0.key != "type" }]
        }
        return body
    }

    static func messages(_ history: [[String: Any]]) -> [[String: Any]] {
        history.flatMap { message -> [[String: Any]] in
            guard let role = message["role"] as? String, let blocks = message["content"] as? [[String: Any]] else { return [message] }
            var calls = [[String: Any]](), results = [[String: Any]](), parts = [[String: Any]]()
            for block in blocks {
                switch block["type"] as? String {
                case "tool_use":
                    let input = (try? ClaudeWire.data(block["input"] as? [String: Any] ?? [:])) ?? Data("{}".utf8)
                    calls.append(["id": block["id"] ?? "", "type": "function",
                                  "function": ["name": block["name"] as? String ?? "", "arguments": String(decoding: input, as: UTF8.self)]])
                case "tool_result": results.append(["role": "tool", "tool_call_id": block["tool_use_id"] ?? "", "content": block["content"] ?? ""])
                case "image":
                    let source = block["source"] as? [String: Any]
                    parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + (source?["data"] as? String ?? "")]])
                default: parts.append(["type": "text", "text": block["text"] ?? ""])
                }
            }
            if role == "assistant" {
                var out: [String: Any] = ["role": role, "content": parts.compactMap { $0["text"] as? String }.joined(separator: "\n")]
                if !calls.isEmpty { out["tool_calls"] = calls }
                return [out]
            }
            return results + (parts.isEmpty ? [] : [["role": role, "content": parts]])
        }
    }
    static func step(in data: Data) -> (name: String, input: [String: Any])? {
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let message = (answer?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
        guard let call = (message?["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any], let name = call["name"] as? String,
              let input = RouterTuning.object(call["arguments"] as? String) else { return nil }
        return (name, input)
    }
    static func wrong(key: String) -> String? {
        guard key.hasPrefix("sk-or-"), key.utf8.count > 8, key.utf8.count < 400, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            return "Copy an API key from openrouter.ai first. It starts with sk-or-."
        }
        return nil
    }
}

extension RouterService {
    /// What is wrong with a pasted key, before it goes anywhere.
    func wrong(key: String) -> String? { self == .claude ? ClaudeWire.wrong(key: key) : RouterWire.wrong(key: key) }
    /// Free to ask. It opens the connection and says whether a key works.
    func hello(key: String, timeout: TimeInterval) -> URLRequest {
        self == .claude ? ClaudeWire.request("models?limit=1", key: key, timeout: timeout) : RouterWire.request("key", key: key, timeout: timeout)
    }
    func step(in data: Data) -> (name: String, input: [String: Any])? { self == .claude ? ClaudeWire.step(in: data) : RouterWire.step(in: data) }
    func reader(_ model: String) -> any StreamReader { self == .claude ? ClaudeReader(model: model) : RouterReader() }
}
extension RouterSetup {
    /// The model alone decides where this goes.
    func request(_ messages: [[String: Any]], hands: RouterModel, folds: Bool, key: String, stream: Bool = true, timeout: TimeInterval) throws -> URLRequest {
        var body = body(messages, hands: hands, folds: folds)
        body["stream"] = stream
        var request = hands.service == .claude ? ClaudeWire.request("messages", key: key, timeout: timeout) : RouterWire.request("chat/completions", key: key, timeout: timeout)
        request.httpMethod = "POST"
        request.httpBody = try ClaudeWire.data(body)
        return request
    }
}

/// Reads one answer from OpenRouter, line by line. It names the cost itself.
struct RouterReader: StreamReader {
    private var places = [Int: Int](), ids = [String]()
    private(set) var dollars = 0.0
    private(set) var ended = false

    mutating func pieces(_ line: String) throws -> [ClaudePiece] {
        guard line.hasPrefix("data:") else { return [] }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { ended = true; return [] }
        guard let event = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else { return [] }
        if let error = event["error"] as? [String: Any] {
            throw ClaudeTrouble(status: error["code"] as? Int ?? 500, body: Data(data.utf8), service: .openRouter)
        }
        if let cost = ((event["usage"] as? [String: Any])?["cost"] as? NSNumber)?.doubleValue { dollars = cost }
        guard let choice = (event["choices"] as? [[String: Any]])?.first else { return [] }
        let delta = choice["delta"] as? [String: Any]
        var out = [ClaudePiece]()
        if let text = delta?["content"] as? String, !text.isEmpty { out.append(.text(text)) }
        for call in delta?["tool_calls"] as? [[String: Any]] ?? [] {
            let index = call["index"] as? Int ?? 0, function = call["function"] as? [String: Any]
            let id = call["id"] as? String ?? "", known = places[index]
            // Some makers number every step 0. A new id is still a new step.
            if let name = function?["name"] as? String, !name.isEmpty, known == nil || (!id.isEmpty && id != ids[known!]) {
                places[index] = ids.count
                ids.append(id.isEmpty ? "step_\(ids.count)_\(UUID().uuidString.prefix(8))" : id)
                out.append(.step(id: ids.last!, name: name))
            }
            if let more = function?["arguments"] as? String, !more.isEmpty, let place = places[index] { out.append(.arguments(place, more)) }
        }
        if let why = choice["finish_reason"] as? String {
            if why == "content_filter" { throw ClaudeTrouble(status: 200, type: "refusal", service: .openRouter) }
            if why == "error" { throw ClaudeTrouble(status: 502, type: why, service: .openRouter) }
            ended = true
            out.append(.stop(why == "length" ? "max_tokens" : why))
        }
        return out
    }
}

/// OpenRouter's public list of models.
enum RouterCatalog {
    static func models() async throws -> [RouterModel] {
        let (data, _) = try await URLSession(configuration: .ephemeral).data(from: URL(string: RouterWire.base + "models")!)
        return read(data)
    }
    /// Only models that can see a picture and answer with steps.
    static func read(_ data: Data) -> [RouterModel] {
        let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return all.compactMap { entry in
            guard let id = entry["id"] as? String, id.contains("/"), !id.contains(":"), !id.hasPrefix("~"), !id.hasPrefix("openrouter/"),
                  let shape = entry["architecture"] as? [String: Any],
                  (shape["input_modalities"] as? [String])?.contains("image") == true, (shape["output_modalities"] as? [String])?.contains("text") == true,
                  (entry["supported_parameters"] as? [String])?.contains("tools") == true else { return nil }
            if let known = RouterModel.tested(.openRouter).first(where: { $0.id == id }) { return known }
            let full = entry["name"] as? String ?? id, parts = full.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let price = entry["pricing"] as? [String: Any]
            func cost(_ key: String) -> Double { Double(price?[key] as? String ?? "") ?? 0 }
            let thought = entry["reasoning"] as? [String: Any], efforts = thought?["supported_efforts"] as? [String] ?? []
            let calm = thought == nil ? nil : thought?["mandatory"] as? Bool == true
                ? ["minimal", "low", "medium"].first(where: efforts.contains).map { "{\"effort\":\"\($0)\"}" } : #"{"enabled":false}"#
            // About seven steps a request, 3,000 tokens in and 70 out each.
            let cents = 10 * 7 * (3000 * cost("prompt") + 70 * cost("completion")) * 100
            return RouterModel(id: id, name: parts.last ?? id, maker: parts.count > 1 ? parts[0] : id.split(separator: "/").first.map { $0.capitalized } ?? "",
                               pixels: RouterModel.counted(id), chains: RouterModel.chained(id), reasoning: calm, cents: cents > 0 ? cents : nil)
        }
    }
    /// A model by its full name. The part after a colon, such as `:nitro`, picks
    /// how it runs, and the list leaves it out.
    static func find(_ id: String, in list: [RouterModel]) -> RouterModel? {
        let plain = id.split(separator: ":").first.map(String.init) ?? id
        guard let found = list.first(where: { $0.id == plain }) else { return nil }
        guard plain != id else { return found }
        return RouterModel(id: id, name: "\(found.name) (\(id.dropFirst(plain.count + 1)))", maker: found.maker, pixels: found.pixels, chains: found.chains, reasoning: found.reasoning)
    }
}

/// Sign in with OpenRouter. The owner approves it on OpenRouter's page and can
/// set a spending limit there. The app gets a key, never a password.
enum RouterLogin {
    static func address(callback: String, verifier: String) -> URL {
        let hash = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var url = URLComponents(string: "https://openrouter.ai/auth")!
        url.queryItems = [URLQueryItem(name: "callback_url", value: callback), URLQueryItem(name: "code_challenge", value: hash),
                          URLQueryItem(name: "code_challenge_method", value: "S256")]
        return url.url!
    }
    /// Nil if OpenRouter didn't hand out a key.
    static func key(code: String, verifier: String) async throws -> String? {
        var request = URLRequest(url: URL(string: RouterWire.base + "auth/keys")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["key"] as? String
    }
}
