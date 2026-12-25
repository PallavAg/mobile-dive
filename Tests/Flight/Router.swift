// Checks for OpenRouter as an optional choice.
import Foundation

/// Requests to OpenRouter and its streamed answers. No key, network or phone.
@main enum RouterChecks {
    static func check(_ ok: Bool, _ what: String) { if !ok { fatalError("FAILED: " + what) } }
    static func main() throws {
        services()
        try apart()
        try body()
        try history()
        try stream()
        errors()
        catalog()
        login()
        print("Passed OpenRouter requests, streaming, history, cost, errors, models and keys")
    }

    static func services() {
        check(Brain.mix.service == .claude && Brain.router.service == .openRouter && Brain.skydive.service == nil, "who answers")
        check(Brain.allCases.map(\.title) == ["Claude", "Skydive", "OpenRouter"], "their order and names")
        check(RouterModel.named("claude-sonnet-9").service == .claude && RouterModel.named("anthropic/claude-sonnet-5.6").service == .openRouter, "the name says whose model it is")
        for service in RouterService.allCases {
            check(RouterModel.tested(service).allSatisfy { $0.service == service && $0.passed != nil }, "tested models belong to \(service)")
            check(RouterSetup.Preset.allCases.allSatisfy { $0.model(service).service == service }, "places belong to \(service)")
            check(RouterSetup.first(service).hands.service == service, "first setup")
        }
        check(RouterSetup.first(.claude).hands.id == "claude-sonnet-5-6", "Claude starts with Sonnet")
    }

    /// The model decides where a request goes, and only that service's key fits.
    static func apart() throws {
        for (service, host) in [(RouterService.claude, "api.anthropic.com"), (.openRouter, "openrouter.ai")] {
            let setup = RouterSetup.first(service)
            let request = try setup.request([["role": "user", "content": "Hi"]], hands: setup.fitted, folds: false, key: "KEY", timeout: 20)
            check(request.url?.scheme == "https" && request.url?.host == host && request.httpMethod == "POST", "goes to \(host)")
            check(service.hello(key: "KEY", timeout: 5).url?.host == host, "says hello to \(host)")
        }
        let routed = try RouterSetup.first(.openRouter).request([], hands: RouterSetup.first(.openRouter).fitted, folds: false, key: "KEY", timeout: 20)
        check(routed.value(forHTTPHeaderField: "Authorization") == "Bearer KEY" && routed.value(forHTTPHeaderField: "x-api-key") == nil, "headers")
        check(RouterService.openRouter.wrong(key: "sk-or-v1-abc123") == nil && RouterService.claude.wrong(key: "sk-ant-api03-abc") == nil, "each key at home")
        for bad in ["sk-ant-api03-abc", "sk-ant-oat01-abc", "", "hello", "sk-or-v1-a b", "sk-or-", "sk-or-" + String(repeating: "a", count: 500)] {
            check(RouterService.openRouter.wrong(key: bad) != nil, "refused: " + bad.prefix(20))
        }
        check(RouterService.claude.wrong(key: "sk-or-v1-abc") != nil, "an OpenRouter key never goes to Anthropic")
    }

    static func body() throws {
        var setup = RouterSetup(hands: RouterModel.tested(.openRouter)[0])
        let photo = ClaudeWire.photo(Data([1, 2, 3]), words: "The screen now:")
        let body = setup.body([["role": "user", "content": "Hi"], photo], hands: setup.fitted, folds: false)
        check(body["model"] as? String == "openai/gpt-6.1-terra" && body["stream"] as? Bool == true, "model and stream")
        check(body["system"] == nil && body["output_config"] == nil, "nothing only Claude knows")
        let provider = body["provider"] as? [String: String]
        check(provider?["data_collection"] == "deny" && provider?["sort"] == "latency", "nobody keeps the screen")
        let messages = body["messages"] as! [[String: Any]]
        check(messages.map { $0["role"] as! String } == ["system", "user", "user"], "roles")
        let parts = messages[2]["content"] as! [[String: Any]]
        check(parts[0]["type"] as? String == "text" && parts[1]["type"] as? String == "image_url", "picture")
        check((parts[1]["image_url"] as? [String: String])?["url"] == "data:image/jpeg;base64,AQID", "picture bytes")
        for tool in body["tools"] as! [[String: Any]] {
            let function = tool["function"] as? [String: Any]
            check(tool["type"] as? String == "function" && function?["name"] is String && function?["parameters"] is [String: Any] && function?["type"] == nil, "tool shape")
        }
        setup.tuning.thinking = .high
        setup.tuning.json = #"{"provider":{"sort":"price"},"messages":[],"stream":false,"tools":[],"top_p":0.5}"#
        let own = setup.body([["role": "user", "content": "Hi"]], hands: setup.fitted, folds: false), rules = own["provider"] as? [String: String]
        check((own["reasoning"] as? [String: String])?["effort"] == "high" && own["top_p"] as? Double == 0.5, "own settings win")
        check(rules?["sort"] == "price" && rules?["data_collection"] == "deny", "own settings keep our rules")
        check(own["stream"] as? Bool == true && (own["messages"] as! [Any]).count == 2 && !(own["tools"] as! [Any]).isEmpty, "own settings can't break a call")
    }

    static func history() throws {
        let steps = [ClaudeStep(id: "a", name: "tap", arguments: #"{"y":2,"x":1}"#), ClaudeStep(id: "b", name: "ignore", arguments: "")]
        let turn = ClaudeWire.turn(said: "On it.", steps: steps, results: ["a": (true, "ok. ")])
        let out = RouterWire.messages([["role": "user", "content": "One"]] + turn + [["role": "user", "content": "Two"]])
        check(out.map { $0["role"] as! String } == ["user", "assistant", "tool", "tool", "user"], "a result for every step, before anything else")
        let calls = out[1]["tool_calls"] as! [[String: Any]]
        check(out[1]["content"] as? String == "On it." && calls.map { $0["id"] as! String } == ["a", "b"], "steps")
        let first = calls[0]["function"] as! [String: String], second = calls[1]["function"] as! [String: String]
        check(first == ["name": "tap", "arguments": #"{"x":1,"y":2}"#] && second["arguments"] == "{}", "arguments are JSON in words")
        check(out[2]["tool_call_id"] as? String == "a" && out[2]["content"] as? String == "ok. " && out[3]["tool_call_id"] as? String == "b", "results")
        // Neighbours joined for Claude still come apart in the right order.
        let mixed = RouterWire.messages(ClaudeWire.joined(turn + [["role": "user", "content": "Two"]]))
        check(mixed.map { $0["role"] as! String } == ["assistant", "tool", "tool", "user"], "joined messages come apart")
    }

    static func stream() throws {
        var reader = RouterReader()
        func feed(_ lines: String...) throws -> [ClaudePiece] { try lines.flatMap { try reader.pieces($0) } }
        func delta(_ json: String, _ end: String = "null") -> String { #"data: {"choices":[{"index":0,"delta":\#(json),"finish_reason":\#(end)}]}"# }
        check(try feed(": OPENROUTER PROCESSING", "", "data: nonsense", delta(#"{"role":"assistant","content":""}"#)).isEmpty, "nothing to act on")
        var steps = [ClaudeStep](), text = "", stop = ""
        for piece in try feed(delta(#"{"content":"Hi"}"#),
                              delta(#"{"tool_calls":[{"index":0,"id":"t1","type":"function","function":{"name":"tap","arguments":""}}]}"#),
                              delta(#"{"tool_calls":[{"index":0,"function":{"arguments":"{\"x\":1,"}}]}"#),
                              delta(#"{"tool_calls":[{"index":0,"function":{"arguments":"\"y\":2}"}},{"index":1,"id":"t2","function":{"name":"ignore","arguments":"{}"}}]}"#),
                              delta("{}", #""tool_calls""#)) {
            switch piece {
            case .text(let words): text += words
            case .step(let id, let name): steps.append(ClaudeStep(id: id, name: name))
            case .arguments(let index, let more): steps[index].arguments += more
            case .stop(let why): stop = why
            }
        }
        check(text == "Hi" && steps.map(\.id) == ["t1", "t2"] && steps.map(\.name) == ["tap", "ignore"], "steps in order")
        check(steps[0].arguments == #"{"x":1,"y":2}"# && steps[1].arguments == "{}" && stop == "tool_calls", "arguments")
        check(try feed(#"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"cost":0.0125}}"#, "data: [DONE]").allSatisfy { if case .stop = $0 { true } else { false } }, "the bill")
        check(reader.ended && abs(reader.dollars - 0.0125) < 1e-9, "cost")

        // Some makers number every step 0, or leave its name out of the id.
        var loose = RouterReader(), names = [String](), ids = [String]()
        for line in [delta(#"{"tool_calls":[{"index":0,"id":"p","function":{"name":"tap","arguments":"{}"}}]}"#), delta(#"{"tool_calls":[{"index":0,"id":"q","function":{"name":"press","arguments":"{}"}}]}"#),
                     delta(#"{"tool_calls":[{"index":1,"function":{"name":"wait","arguments":"{}"}}]}"#)] {
            for case .step(let id, let name) in try loose.pieces(line) { ids.append(id); names.append(name) }
        }
        check(names == ["tap", "press", "wait"] && Set(ids).count == 3 && !ids.contains(""), "every step has an id of its own")

        var full = RouterReader()
        guard case .stop("max_tokens")? = try full.pieces(delta("{}", #""length""#)).first else { fatalError("FAILED: ran out of room") }
        var cut = RouterReader()
        _ = try cut.pieces(delta(#"{"content":"Hal"}"#))
        check(!cut.ended, "half an answer isn't one")
        for (line, status, again) in [(#"data: {"error":{"code":502,"message":"m"},"choices":[{"delta":{},"finish_reason":"error"}]}"#, 502, true), (#"data: {"error":{"code":429,"message":"m"}}"#, 429, true),
                                      (#"data: {"error":{"code":"server_error","message":"m"}}"#, 500, true)] {
            do { _ = try reader.pieces(line); check(false, "should throw") } catch let trouble as ClaudeTrouble { check(trouble.status == status && trouble.again == again && trouble.service == .openRouter, line) }
        }
        do { _ = try reader.pieces(delta("{}", #""content_filter""#)); check(false, "should throw") } catch let trouble as ClaudeTrouble { check(trouble.declined && !trouble.again, "a refusal isn't asked again") }
        let whole = Data(#"{"choices":[{"message":{"content":null,"tool_calls":[{"id":"t","type":"function","function":{"name":"tap","arguments":"{\"x\":5,\"y\":6}"}}]}}]}"#.utf8)
        let step = RouterService.openRouter.step(in: whole)
        check(step?.name == "tap" && step?.input["x"] as? Int == 5 && RouterService.openRouter.step(in: Data("{}".utf8)) == nil, "whole answer")
    }

    static func errors() {
        func trouble(_ status: Int, _ more: String = "") -> ClaudeTrouble {
            ClaudeTrouble(status: status, body: Data(#"{"error":{"code":\#(status),"message":"Words"\#(more)}}"#.utf8), service: .openRouter)
        }
        for status in [400, 401, 402, 403, 404, 413] { check(!trouble(status).again, "\(status) isn't asked again") }
        for status in [408, 429, 500, 502, 503] { check(trouble(status).again, "\(status) is") }
        check(trouble(401).account && !trouble(402).account && trouble(400).said == "Words", "only a bad key asks for a new one")
        for status in [400, 401, 402, 403, 404, 408, 413, 429, 500, 503] {
            let words = trouble(status).message
            check(!words.contains("Claude") && !words.contains("Anthropic"), "names the right service: \(words)")
        }
        check(trouble(403, #","metadata":{"limit_source":"api_key_budget"}"#).message.contains("limit"), "a spending limit says so")
        check(!ClaudeTrouble(status: 200, type: "refusal", service: .openRouter).message.contains("Claude"), "a refusal too")
        check(ClaudeTrouble(status: 401, type: "").message.contains("Claude"), "Claude is still named for Claude")
    }

    static func catalog() {
        let list = RouterCatalog.read(Data(#"{"data":[{"id":"openai/x","name":"OpenAI: X","architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"supported_parameters":["tools"],"pricing":{"prompt":"0.000001","completion":"0.000005"},"reasoning":{"mandatory":true,"supported_efforts":["high","low"]}},{"id":"a/blind","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"]},{"id":"openai/x:batch","name":"OpenAI: X batch","architecture":{"input_modalities":["image"],"output_modalities":["text"]},"supported_parameters":["tools"]}]}"#.utf8))
        check(list.map(\.id) == ["openai/x"] && list[0].name == "X" && list[0].maker == "OpenAI" && list[0].pixels, "only models that see and use tools")
        check(list[0].reasoning == #"{"effort":"low"}"# && (list[0].cents ?? 0) > 0, "thinks as little as it may")
        check(RouterCatalog.find("openai/x:nitro", in: list)?.id == "openai/x:nitro" && RouterCatalog.find("openai/y", in: list) == nil, "by name")
        // What the build before OpenRouter's return saved.
        let before = Data(#"{"hands":{"id":"claude-opus-5-6","name":"Claude Opus 5.6","maker":"Anthropic","pixels":true,"effort":"low","pace":1.8,"passed":14,"cents":123},"eager":false,"instant":true,"tuned":{"thinking":"high"}}"#.utf8)
        let kept = try! JSONDecoder().decode(RouterSetup.self, from: before)
        check(kept.hands.id == "claude-opus-5-6" && !kept.eager && kept.tuning.thinking == .high, "an older setup still opens")
        check(RouterModel.named("acme/seer").maker == "Acme" && !RouterModel.named("acme/seer").pixels, "one the owner named")
        check(try! JSONDecoder().decode(RouterSetup.self, from: JSONEncoder().encode(RouterSetup(hands: list[0]))).hands == list[0], "survives a restart")
    }

    static func login() {
        let url = RouterLogin.address(callback: "http://localhost:1456/callback/abc", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let fields = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        check(url.host == "openrouter.ai" && url.path == "/auth" && fields["code_challenge_method"] == "S256", "sign-in page")
        // The example in RFC 7636.
        check(fields["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM" && fields["callback_url"] == "http://localhost:1456/callback/abc", "challenge")
    }
}
