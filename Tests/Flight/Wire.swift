// Checks for the direct connection to Claude.
import Foundation

/// Requests to Claude and its streamed answers. No key, network or phone.
@main enum WireChecks {
    static func main() throws {
        try body()
        try history()
        try stream()
        errors()
        keys()
        print("Passed Claude requests, streaming, history, cost, errors and keys")
    }
    static func check(_ ok: Bool, _ what: String) { if !ok { fatalError("FAILED: " + what) } }

    static func body() throws {
        var setup = RouterSetup(hands: RouterSetup.Preset.balanced.model(.claude))
        check(setup.hands.id == "claude-sonnet-5-6", "Sonnet 5.6 is the default")
        let body = setup.body([["role": "user", "content": "Hi"]], hands: setup.fitted, folds: false)
        check(body["model"] as? String == "claude-sonnet-5-6" && body["stream"] as? Bool == true, "model and stream")
        check((body["output_config"] as? [String: Any])?["effort"] as? String == "low", "low effort by default")
        // Claude 5.6 turns down each of these, or they belong to another service.
        for gone in ["temperature", "top_p", "top_k", "reasoning", "provider", "usage", "tool_choice", "thinking"] { check(body[gone] == nil, gone) }
        let system = body["system"] as! [[String: Any]]
        check(system.count == 1 && (system[0]["text"] as! String).contains("in pixels of the picture"), "instructions count in pixels")
        check((system[0]["cache_control"] as? [String: String])?["type"] == "ephemeral", "instructions are cached")
        check((body["messages"] as! [[String: Any]]).allSatisfy { $0["role"] as? String != "system" }, "no system message")
        for tool in body["tools"] as! [[String: Any]] {
            check(Set(tool.keys) == ["name", "description", "input_schema"], "tool shape")
            check((tool["input_schema"] as? [String: Any])?["type"] as? String == "object", "tool schema")
        }
        // Cached instructions only count while the bytes are the same every time.
        let again = setup.body([["role": "user", "content": "Hi"]], hands: setup.fitted, folds: false)
        check(try ClaudeWire.data(body) == ClaudeWire.data(again), "same bytes")
        setup.tuning.thinking = .high
        setup.tuning.json = "{\u{201C}stream\u{201D}: false, \"system\": \"x\", \"max_tokens\": 9000}"
        let own = setup.body([], hands: setup.fitted, folds: false)
        check((own["output_config"] as? [String: Any])?["effort"] as? String == "high" && own["max_tokens"] as? Int == 9000, "own settings win")
        check(own["stream"] as? Bool == true && own["system"] is [[String: Any]], "own settings can't break a call")
        check(RouterModel.tested(.claude).map(\.id) == ["claude-haiku-5-5", "claude-sonnet-5-6", "claude-opus-5-6"] && RouterModel.tested(.claude).allSatisfy(\.pixels), "Claude only, in pixels")
        check(RouterModel.counted("claude-anything") && !RouterModel.counted("other/model"), "how a model counts")
    }

    static func history() throws {
        let steps = [ClaudeStep(id: "a", name: "tap", arguments: #"{"x":1,"y":2}"#), ClaudeStep(id: "b", name: "ignore", arguments: ""),
                     ClaudeStep(id: "c", name: "type_text", arguments: #"{"text":"cut o"#)]
        let turn = ClaudeWire.turn(said: "", steps: steps, results: ["a": (true, "ok. "), "b": (false, "failed. No.")])
        check(turn.count == 2 && turn[0]["role"] as? String == "assistant" && turn[1]["role"] as? String == "user", "one turn each")
        let asked = turn[0]["content"] as! [[String: Any]], told = turn[1]["content"] as! [[String: Any]]
        // Empty text is refused by Claude, and so is a step without its result.
        check(asked.map { $0["type"] as! String } == ["tool_use", "tool_use", "tool_use"], "no empty text")
        check(asked.allSatisfy { $0["input"] is [String: Any] }, "input is always an object")
        check((asked[0]["input"] as! [String: Any])["x"] as? Int == 1 && (asked[2]["input"] as! [String: Any]).isEmpty, "input is what was sent")
        check(told.map { $0["tool_use_id"] as! String } == ["a", "b", "c"], "every step has a result")
        check(told.map { $0["is_error"] as? Bool ?? false } == [false, true, true], "failures are marked")
        check((ClaudeWire.turn(said: "On it.", steps: steps, results: [:])[0]["content"] as! [[String: Any]])[0]["text"] as? String == "On it.", "words come first")

        let joined = ClaudeWire.joined([["role": "user", "content": "One"], ["role": "assistant", "content": "OK."]] + turn
            + [["role": "user", "content": "Two"], ["role": "user", "content": [["type": "text", "text": "The screen now:"]]]])
        check(joined.map { $0["role"] as! String } == ["user", "assistant", "user"], "roles take turns")
        let last = joined[2]["content"] as! [[String: Any]]
        check(last.map { $0["type"] as! String } == ["tool_result", "tool_result", "tool_result", "text", "text"], "results come first")

        // A long call forgets its oldest requests, never half of a step.
        var long = [[String: Any]]()
        for n in 0..<60 { long.append(["role": "user", "content": "Request \(n)"]); long += turn }
        let short = ClaudeWire.trimmed(long)
        check(short.count <= 90 && short.count > 80 && short[0]["content"] is String, "starts at a request")
        let single = [["role": "user", "content": "Old"], ["role": "assistant", "content": "OK."], ["role": "user", "content": "Only"]] + (0..<80).flatMap { _ in turn }
        check(ClaudeWire.trimmed(single)[0]["content"] as? String == "Only", "the current request always stays")
        // What Claude refused must not be sent again with the next request.
        check(ClaudeWire.without("Only", in: single).count == 2 && ClaudeWire.without("Never said", in: single).count == single.count, "a refused request goes")
    }

    static func stream() throws {
        var reader = ClaudeReader(model: "claude-sonnet-5-6")
        func feed(_ lines: String...) throws -> [ClaudePiece] { try lines.compactMap { try reader.read($0) } }
        _ = try feed("event: message_start", #"data: {"type":"message_start","message":{"usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":10000,"output_tokens":1}}}"#)
        check(abs(reader.dollars - (0.002 + 0.005 + 0.001 + 0.00001)) < 1e-9, "input is counted at once")
        // Thinking comes first and takes a place of its own.
        check(try feed(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
                       #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"x"}}"#, #"data: {"type":"ping"}"#,
                       #"data: {"type":"something_new"}"#, "", "data: nonsense").isEmpty, "nothing to act on")
        var steps = [ClaudeStep](), text = ""
        for piece in try feed(#"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
                              #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hi"}}"#,
                              #"data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"tap","input":{}}}"#,
                              #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"x\":1,"}}"#,
                              #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"y\":2}"}}"#,
                              #"data: {"type":"content_block_stop","index":2}"#,
                              #"data: {"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"t2","name":"ignore","input":{}}}"#) {
            switch piece {
            case .text(let words): text += words
            case .step(let id, let name): steps.append(ClaudeStep(id: id, name: name))
            case .arguments(let index, let more): steps[index].arguments += more
            case .stop: check(false, "too early")
            }
        }
        check(text == "Hi" && steps.map(\.id) == ["t1", "t2"] && steps[0].arguments == #"{"x":1,"y":2}"# && steps[1].arguments.isEmpty, "steps in order")
        let end = try feed(#"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":100}}"#, #"data: {"type":"message_stop"}"#)
        guard end.count == 1, case .stop("tool_use") = end[0] else { fatalError("FAILED: stop reason") }
        check(reader.ended && abs(reader.dollars - (0.008 + 0.001)) < 1e-9, "output is a running total, not a sum")

        for (line, status) in [(#"data: {"type":"error","error":{"type":"overloaded_error","message":"m"}}"#, 529), (#"data: {"type":"error","error":{"type":"rate_limit_error"}}"#, 429),
                               (#"data: {"type":"error","error":{"type":"api_error"}}"#, 500)] {
            do { _ = try reader.read(line); check(false, "should throw") } catch let trouble as ClaudeTrouble { check(trouble.status == status && trouble.again, line) }
        }
        do { _ = try reader.read(#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":1}}"#); check(false, "should throw") }
        catch let trouble as ClaudeTrouble { check(trouble.declined && !trouble.again, "a refusal isn't asked again") }
        // The one-tap test gets a whole answer instead of a stream.
        let whole = Data(#"{"content":[{"type":"thinking","thinking":""},{"type":"tool_use","id":"t","name":"tap","input":{"x":5,"y":6}}],"stop_reason":"tool_use"}"#.utf8)
        let step = ClaudeWire.step(in: whole)
        check(step?.name == "tap" && step?.input["x"] as? Int == 5 && ClaudeWire.step(in: Data("{}".utf8)) == nil, "whole answer")
    }

    static func errors() {
        func trouble(_ status: Int, _ type: String, code: String? = nil, wait: String? = nil) -> ClaudeTrouble {
            let details = code.map { #","details":{"error_code":"\#($0)"}"# } ?? ""
            return ClaudeTrouble(status: status, body: Data(#"{"type":"error","error":{"type":"\#(type)","message":"Words"\#(details)}}"#.utf8), wait: wait)
        }
        for (status, type) in [(400, "invalid_request_error"), (401, "authentication_error"), (402, "billing_error"), (403, "permission_error"), (404, "not_found_error"), (413, "request_too_large")] {
            check(!trouble(status, type).again, "\(status) isn't asked again")
        }
        for (status, type) in [(429, "rate_limit_error"), (500, "api_error"), (504, "timeout_error"), (529, "overloaded_error")] { check(trouble(status, type).again, "\(status) is") }
        check(!trouble(429, "rate_limit_error", code: "enforced_spend_limit_reached").again, "a spending limit doesn't pass by itself")
        check(trouble(429, "rate_limit_error", wait: "7").pause(1) == 7 && trouble(529, "overloaded_error").pause(1) < 1, "waits as told")
        check(trouble(529, "overloaded_error").pause(3) > trouble(529, "overloaded_error").pause(1), "waits longer each time")
        check(!trouble(429, "rate_limit_error", wait: "600").again, "nobody waits ten minutes on a call")
        check(trouble(401, "authentication_error").account && !trouble(402, "billing_error").account, "only a bad key asks for a new one")
        for status in [400, 401, 402, 403, 404, 413, 429, 500, 529] { check(!trouble(status, "x").message.contains("OpenRouter"), "names Claude") }
    }

    static func keys() {
        check(ClaudeWire.wrong(key: "sk-ant-api03-abc") == nil, "an API key")
        // A Claude login is not an API key, and Anthropic doesn't allow it here.
        for bad in ["sk-ant-oat01-abc", "sk-ant-ort01-abc", "sk-ant-admin01-abc", "sk-or-v1-abc", "", "hello", "sk-ant-api03-a b", "sk-ant-" + String(repeating: "a", count: 500)] {
            check(ClaudeWire.wrong(key: bad) != nil, bad)
        }
        let request = ClaudeWire.request("messages", key: "KEY", timeout: 20)
        check(request.url?.absoluteString == "https://api.anthropic.com/v1/messages" && request.value(forHTTPHeaderField: "x-api-key") == "KEY", "goes to Anthropic")
        check(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21" && request.value(forHTTPHeaderField: "Authorization") == nil, "headers")
    }
}
