import Foundation

@main @MainActor final class Feedback {
    static func main() async {
        UserDefaults.standard.register(defaults: [TypingLayout.preference: TypingLayout.defaultID])
        let instructions = PilotInstructions(width: 720, height: 1280).text
        precondition(instructions.contains("dy -8") && instructions.contains("computer.hotkey named selectall"))
        let motion = ScrollFeedback(lift: 10)
        precondition(!motion.ready(captured: 9.9, moving: false, now: 10.1))
        precondition(!motion.ready(captured: 10.1, moving: true, now: 10.2))
        precondition(motion.ready(captured: 10.2, moving: false, now: 10.21))
        precondition(motion.ready(captured: 10.1, moving: true, now: 10.3))
        precondition(motion.ready(captured: 9.9, moving: false, now: 10.3))
        precondition(motion.ready(captured: 10.45, moving: true, now: 10.46))

        var voice = VoiceDeliveryWatch()
        precondition(!voice.stalled(at: 1, delivered: 0, listening: true))
        precondition(!voice.stalled(at: 20, delivered: 0, listening: true))
        precondition(!voice.stalled(at: 21, delivered: 480, listening: true))
        precondition(!voice.stalled(at: 28, delivered: 960, listening: true))
        precondition(!voice.stalled(at: 31, delivered: 960, listening: false))
        precondition(!voice.stalled(at: 37, delivered: 960, listening: true))
        precondition(voice.stalled(at: 39, delivered: 960, listening: true))
        precondition(!voice.stalled(at: 40, delivered: 1440, listening: true))

        let call = Feedback()
        var hits = [Gesture]()
        call.perform = { hits.append($0); call.changedAt = call.now; return true }
        for partial in ["Go home", "Press return", "Scroll down", "Type cat"] {
            call.listen(.init(text: partial, final: false, finished: 0.99))
            precondition(call.work == nil && call.early == nil && hits.isEmpty)
        }
        call.listen(.init(text: "Type Cat", final: true, finished: 1))
        await call.work?.value
        precondition(hits == [.text("Cat")] && call.history.count == 2)
        call.perform = { hits.append($0); return false }
        call.listen(.init(text: "Press return", final: true, finished: 1))
        await call.work?.value
        precondition(hits == [.text("Cat"), .enter] && call.warned)

        call.perform = { hits.append($0); call.view += 1; return true }
        let completed = await call.deliver([.text("first"), .text("second"), .enter])
        precondition(!completed && hits.count == 3 && hits.last == .text("first"))
        call.perform = { hits.append($0); return true }
        for (name, arguments) in [("scroll", #"{"direction":"down"}"#), ("press", #"{"button":"select_all"}"#),
                                  ("type_text", #"{"text":"Cat"}"#), ("press_and_hold", #"{"x":50,"y":500}"#)] {
            var moved = 0.0, refresh = false, patience = 0.0, over = false
            let result = await call.carryOut(Step(name: name, arguments: arguments), words: "", first: true,
                moved: &moved, needsPicture: &refresh, patience: &patience, over: &over)
            precondition(result.ok && refresh && moved > 0)
        }
        let gate = Gate(open: false)
        let waiting = Task { await gate.wait() }
        await Task.yield()
        waiting.cancel()
        let passed = await waiting.value
        precondition(!passed)
        print("Passed scroll feedback, voice corrections, gate cancellation and input continuity")
    }

    enum RouterEars { struct Words { let text: String; let final: Bool; let finished: Double } }
    struct Options { let eager = true, instant = true, pixels = false }
    struct Mic { let lastLoud = 0.0 }
    struct Choice { var say = "" }
    struct Picture { var size = (1000.0, 1000.0) }
    enum Status { case success, failed }
    let setup = Options(), hands = Options(), microphone = Mic(), stage = CallStage()
    let alive = true, calculator = false
    var now: Double { ProcessInfo.processInfo.systemUptime }
    var early: (words: String, gate: Gate)?
    var here: Int?, ahead: String?, choice: Choice?, shown: Picture?
    var counters = [String:Int](), history = [[String:Any]](), line = CallLine()
    var quietAt = 0.0, heardAt = 0.0, hearingAt = 0.0, workedAt = 0.0, changedAt = 0.0
    var view = 1, ignored = false, warned = false, doing = ("", 0.0)
    var work: Task<Void, Never>?, clear: (() -> Bool)?, perform: ((Gesture) async throws -> Bool)?
    var onStep: ((Status) -> Void)?, onHangup: (() -> Void)?
    func echoes(_ words: String) -> Bool { false }
    func wanted(_ words: String) -> String? { words }
    func announce(_ words: String) {}
    func show(_ kind: CallStage.Kind, _ detail: String? = nil) {}
    func glance() {}
    func idle() {}
    func settled() {}
    func note(_ words: String) {}
    func tell(_ words: String) { warned = true }
    func change(within: Double) async { preconditionFailure("input already changed the screen") }
    func open(ahead: String) { preconditionFailure() }
    func begin(_ words: String, gate: Gate, keep: Bool = false) { preconditionFailure() }
    func serve(_ words: String, gate: Gate) async { preconditionFailure("repeated uncertain input") }
    func outdated(_ x: Double, _ y: Double, first: Bool) -> String? { nil }
    func consent(_ question: String) async -> Bool { false }
}
