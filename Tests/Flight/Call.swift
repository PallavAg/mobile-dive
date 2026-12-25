// What a call does when Claude, the internet or the screen is away,
// and when its owner answers a question out loud.
import CoreGraphics
import Foundation

struct GlideError: LocalizedError { let message: String; static func account(_ m: String) -> Self { .init(message: m) } }
final class GlideAccount {}
enum RouterVault { static func read(_ service: RouterService) -> String? { "test" } }
enum SpeechChoice { nonisolated(unsafe) static var aloud = false }

@MainActor final class PhoneCapture {
    var latestFrame: CGImage?
    var lastFrameAt: TimeInterval = 1
    let pose: ScreenPose? = nil
    /// A page with something on it, or black.
    init(black: Bool) {
        let c = CGContext(data: nil, width: 200, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 200, height: 400))
        if !black { c.setFillColor(gray: 1, alpha: 1); for y in 0..<10 { c.fill(CGRect(x: 20, y: y * 40, width: 160, height: 20)) } }
        latestFrame = c.makeImage()
    }
}
final class RouterEars: @unchecked Sendable {
    struct Words: Sendable { let text: String; let final: Bool; let finished: Double }
    nonisolated(unsafe) static var last: RouterEars!
    private let line = AsyncStream.makeStream(of: Words.self)
    let mayRetry = true
    init() { Self.last = self }
    func open() async throws {}
    func send(_ data: Data) {}
    func next() async throws -> Words? { for await words in line.stream { return words }; return nil }
    func hear(_ text: String) { line.continuation.yield(Words(text: text, final: true, finished: 1)) }
    func close() { line.continuation.finish() }
}

/// Answers requests from a list. When the list runs out, the last one repeats.
final class FakeClaude: URLProtocol {
    enum Reply { case offline, busy, silent, step(String, String), words(String) }
    nonisolated(unsafe) static var replies = [Reply](), bodies = [String]()
    static let lock = NSLock()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard request.httpMethod == "POST" else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var piece = [UInt8](repeating: 0, count: 65536)
            while case let n = stream.read(&piece, maxLength: piece.count), n > 0 { body.append(contentsOf: piece[0..<n]) }
        }
        let reply = Self.lock.withLock { () -> Reply in
            Self.bodies.append(String(decoding: body, as: UTF8.self))
            return Self.replies.count > 1 ? Self.replies.removeFirst() : Self.replies[0]
        }
        func send(_ status: Int, _ text: String) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        func event(_ fields: [String: Any]) -> String { "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self) + "\n\n" }
        let end = event(["type": "message_delta", "delta": ["stop_reason": "end_turn"]]) + event(["type": "message_stop"])
        switch reply {
        case .offline: client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        case .silent:
            let wait = request.timeoutInterval
            DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [self] in client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
        case .busy: send(529, #"{"type":"error","error":{"type":"overloaded_error","message":""}}"#)
        case .words(let text): send(200, event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]]) + end)
        case .step(let name, let input):
            send(200, event(["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "s\(Self.bodies.count)", "name": name]])
                + event(["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]]) + end)
        }
    }
}

@main @MainActor enum CallChecks {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAILED: " + what); exit(1) } }
    static var said = [String](), waits = [String?](), asks = [OwnerAsk](), closed = 0, reminded = 0, done = [Gesture](), fault: FlightFault?
    static func open(_ replies: [FakeClaude.Reply], black: Bool = false) async -> (RouterCall, PhoneCapture, Task<Void, Never>) {
        FakeClaude.lock.withLock { FakeClaude.replies = replies; FakeClaude.bodies = [] }
        said = []; waits = []; asks = []; closed = 0; reminded = 0; done = []; fault = nil
        let call = RouterCall(setup: RouterSetup.first(.claude)), screen = PhoneCapture(black: black)
        call.valid = { true }; call.clear = { true }
        call.perform = { done.append($0); return true }
        call.onAnswer = { said.append($0) }
        call.onError = { fault = $0 }
        call.onAsk = { asks.append($0); return true }
        call.onAsked = { _ in closed += 1 }
        call.onWaiting = { waits.append($0) }
        call.onRemind = { reminded += 1 }
        let line = Task { try? await call.connect(account: GlideAccount(), capture: screen, earlier: nil); return }
        await until(2, "connected") { call.alive }
        return (call, screen, line)
    }
    static func until(_ seconds: Double, _ what: String, _ ready: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !ready() { check(Date() < end, "waited for " + what); try? await Task.sleep(for: .milliseconds(20)) }
    }
    static func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    static func main() async {
        // Six seconds without internet, as when Wi-Fi hands over to cellular.
        var (call, screen, line) = await open([.offline])
        RouterEars.last.hear("What is on my screen")
        await rest(6)
        check(fault == nil, "a short outage doesn't end the call")
        check(waits.count == 1 && waits[0]?.contains("internet") == true, "its owner hears about it once")
        FakeClaude.lock.withLock { FakeClaude.replies = [.step("reply", #"{"text":"A list."}"#)] }
        await until(4, "the answer after an outage") { said == ["A list."] }
        check(waits.count == 2 && waits[1] == nil, "and that it is over")
        call.close(); await line.value

        // Overloaded for a moment.
        (call, screen, line) = await open([.busy, .busy, .busy, .busy, .step("reply", #"{"text":"Hi."}"#)])
        RouterEars.last.hear("Say hello to me")
        await until(10, "the answer when Claude is busy") { said == ["Hi."] }
        check(waits.first??.contains("busy") == true && waits.last! == nil && fault == nil, "busy is said, then withdrawn")
        call.close(); await line.value

        // One slip isn't worth a word.
        (call, screen, line) = await open([.offline, .step("reply", #"{"text":"Hi."}"#)])
        RouterEars.last.hear("Say hello to me")
        await until(4, "the answer after one slip") { said == ["Hi."] }
        check(waits.isEmpty, "a single slip stays quiet")
        call.close(); await line.value

        // A question can't be answered yes by voice, but it isn't lost either.
        let question = FakeClaude.Reply.step("confirm", #"{"question":"Delete the note called Groceries?"}"#)
        (call, screen, line) = await open([question, .step("reply", #"{"text":"Deleted."}"#)])
        RouterEars.last.hear("Tidy up my notes")
        await until(4, "the question") { asks.count == 1 }
        for words in ["Yes", "yes please go ahead and do it", "Ja", "go ahead and delete it now", "that’s fine, you can delete it", "I said yes, delete the note called Groceries"] {
            RouterEars.last.hear(words)
            await rest(0.3)
            check(closed == 0 && FakeClaude.bodies.count == 1 && said.isEmpty, "\(words) neither allows it nor drops the question")
        }
        check(reminded == 1, "a reminder to tap, once in a while")
        call.answer(asks[0].id, true)
        await until(4, "the step after a tap") { said == ["Deleted."] }
        check(closed == 1 && FakeClaude.bodies[1].contains("The owner allows it."), "a tap allows it")
        call.close(); await line.value

        // No is safe to take by voice.
        (call, screen, line) = await open([question, .step("reply", #"{"text":"Kept."}"#)])
        RouterEars.last.hear("Tidy up my notes")
        await until(4, "the question") { asks.count == 1 }
        RouterEars.last.hear("No, don’t.")
        await until(4, "a spoken no") { said == ["Kept."] }
        check(FakeClaude.bodies[1].contains("The owner says no: ") && FakeClaude.bodies[1].contains("No, don’t.") && !FakeClaude.bodies[1].contains("allows it"), "a spoken no refuses it")
        call.close(); await line.value

        // Stop ends the whole request, not only the step.
        for words in ["Stop", "Never mind", "Show me the other list instead", "Yes but only the old ones"] {
            (call, screen, line) = await open([question, .step("reply", #"{"text":"Sure."}"#)])
            RouterEars.last.hear("Tidy up my notes")
            await until(4, "the question") { asks.count == 1 }
            RouterEars.last.hear(words)
            await until(4, "\(words) to replace the request") { said == ["Sure."] }
            check(closed == 1 && FakeClaude.bodies[1].contains("The owner says: " + words) && FakeClaude.bodies[1].contains("did not allow"), "\(words) is heard, and the step stays closed")
            call.close(); await line.value
        }

        // Opening an app needs no model, and allows nothing.
        (call, screen, line) = await open([question])
        RouterEars.last.hear("Tidy up my notes")
        await until(4, "the question") { asks.count == 1 }
        RouterEars.last.hear("Open Maps")
        await until(4, "Maps") { done == [.open("maps")] }
        check(closed == 1 && FakeClaude.bodies.count == 1, "only Maps opened")
        call.close(); await line.value

        // A connection that swallows everything.
        (call, screen, line) = await open([.silent])
        call.limit = 4; call.hint = 1
        RouterEars.last.hear("What is on my screen")
        await until(2.5, "a word while nothing answers") { waits.count == 1 }
        await until(4, "the end of a dead connection") { fault != nil }
        check(FakeClaude.bodies.count == 1, "no tries past the limit")
        call.close(); await line.value

        // Something else entirely takes its place, as before.
        (call, screen, line) = await open([question, .step("reply", #"{"text":"Sure."}"#)])
        RouterEars.last.hear("Tidy up my notes")
        await until(4, "the question") { asks.count == 1 }
        RouterEars.last.hear("Tell me what the weather is like today")
        await until(4, "a new request") { said == ["Sure."] }
        check(closed == 1 && !FakeClaude.bodies[1].contains("The owner allows it."), "a new request closes the question unanswered")
        call.close(); await line.value

        // The question, read out loud, comes back through the microphone.
        SpeechChoice.aloud = true
        (call, screen, line) = await open([question, .step("reply", #"{"text":"Kept."}"#)])
        RouterEars.last.hear("Tidy up my notes")
        await until(4, "the question") { asks.count == 1 }
        RouterEars.last.hear("Is this OK? Delete the note called Groceries?")
        await rest(0.3)
        check(closed == 0 && reminded == 0 && FakeClaude.bodies.count == 1, "its own voice isn't an answer")
        SpeechChoice.aloud = false
        call.close(); await line.value

        // A black screen says so, and asks nothing of Claude.
        (call, screen, line) = await open([.words("no")], black: true)
        RouterEars.last.hear("What is on my screen")
        await until(8, "a word about the black screen") { !said.isEmpty }
        check(said[0].contains("see your screen") && FakeClaude.bodies.isEmpty, "says it can't see the screen: \(said)")
        call.close(); await line.value
        _ = screen
        print("Passed outages, busy times, spoken answers and a black screen")
        exit(0)
    }
}
