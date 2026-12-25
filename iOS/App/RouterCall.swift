import CoreGraphics
import Foundation

/// A call without one live model. Apple's speech recognition listens on this
/// phone, and Claude does the steps, straight from Anthropic with the owner's own
/// key. With OpenRouter chosen, a model from there does them instead. Each step sees only the newest screen, so an old one can't mislead it.
@MainActor final class RouterCall: PhoneCall {
    private let microphone = LiveVoice(rate: 16_000)
    var voice: any VoiceInput { microphone }
    private(set) var counters = [String: Int]()
    private(set) var errors = 0
    private(set) var mayRejoin = true
    let setup: RouterSetup
    /// Tests switch it during a call.
    var hands: RouterModel
    init(setup: RouterSetup) { self.setup = setup; hands = setup.fitted }

    var valid: (() -> Bool)?
    var clear: (() -> Bool)?
    var perform: ((Gesture) async throws -> Bool)?
    var onConnected: (() async throws -> Void)?
    var onAnswer: ((String) -> Void)?
    var onAsk: ((OwnerAsk) async -> Bool)?
    var onAsked: ((OwnerAsk) -> Void)?
    var onStep: ((SessionStep) -> Void)?
    var onFrame: (() -> Void)?
    var onError: ((FlightFault?) -> Void)?
    var onHangup: (() -> Void)?
    var onTrouble: ((String) -> Void)?
    var onWaiting: ((String?) -> Void)?
    var onRemind: (() -> Void)?

    private var key = ""
    private var service: RouterService { setup.hands.service }
    private var capture: PhoneCapture?
    private var ears: RouterEars?
    private var active = false, closed = false
    private var now: Double { LinkBox.clock }
    var alive: Bool { active && valid?() == true }
    private let http: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = 20
        setup.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: setup)
    }()

    /// The app or screen in front, as FlightLive counts them.
    private var view: UInt64 = 0
    private var shown: (image: CGImage, view: UInt64, size: (Double, Double))?
    private var excused = false
    private var changedAt = 0.0, seenAt = 0.0, seen = [UInt8]()
    /// Tests with a slow camera wait longer.
    var slack = 1.0
    /// How long a request may go unanswered, and when to say so.
    var limit = 30.0, hint = 8.0
    private var pump: Task<Void, Never>?
    private var line = CallLine()
    private var asked: (id: UUID, yes: Bool?, question: String)?
    /// A question that a new request took the place of. It was not allowed.
    private var unanswered: String?
    /// The words of a spoken no.
    private var refusal = ""

    /// Everything said and done, in words. Pictures are never kept.
    private(set) var history = [[String: Any]]()
    private var work: Task<Void, Never>?
    private var workedAt = 0.0, ignored = false
    /// Speech that wasn't meant for it doesn't count.
    var busyAt: Double { work == nil ? workedAt : now }
    /// A request that started before the owner's pause was long enough to be sure.
    private var early: (words: String, gate: Gate)?
    private(set) var timings = [String]()
    private var quietAt = 0.0
    private var firsts = [Double](), paces = [Double](), answers = 0, requests = 0
    /// An app its owner named while still talking.
    private var ahead: (app: String, done: Task<Bool, Never>)?

    // MARK: Line

    func connect(account: GlideAccount, capture: PhoneCapture, earlier: String?) async throws {
        guard let key = RouterVault.read(service) else { throw GlideError.account("Connect \(service.name) first.") }
        self.key = key
        self.capture = capture
        var greeted = false, failures = 0, opened = 0.0
        // If listening stops, the work goes on while it starts again.
        while true {
            let ears = RouterEars()
            self.ears = ears
            do {
                opened = 0
                try await ears.open()
                // Stop may have come while the recognizer was loading.
                guard !closed else { throw CancellationError() }
                opened = now
                microphone.send = { [weak ears] in ears?.send($0) }
                if !greeted {
                    greeted = true
                    active = true
                    warm()
                    pump = Task { [weak self] in
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(20))
                            await self?.follow()
                        }
                    }
                    try await onConnected?()
                }
                while let words = try await ears.next() {
                    guard active else { return }
                    listen(words)
                }
                return
            } catch {
                ears.close()
                if closed { throw CancellationError() }
                if !active, greeted { return }
                if error is CancellationError || error is GlideError { throw error }
                if opened > 0, now - opened > 20 { failures = 0 }
                failures += 1
                errors += 1
                if let fault = error as? FlightFault {
                    if !greeted || failures > 4 { mayRejoin = ears.mayRetry; throw fault }
                } else if failures > (greeted ? 4 : 1) { mayRejoin = false; throw FlightFault.speech(greeted ? "iOS stopped speech recognition." : "Speech recognition didn’t start.").traced("\((error as NSError).domain) \((error as NSError).code)") }
                onTrouble?("ears \(failures)")
                try await Task.sleep(for: .milliseconds(200 * failures * failures))
            }
        }
    }

    func close() {
        active = false
        closed = true
        microphone.stop()
        pump?.cancel(); pump = nil
        work?.cancel(); work = nil
        early?.gate.shut(); early = nil
        ears?.close(); ears = nil
        capture = nil
        shown = nil
        http.invalidateAndCancel()
        if requests > 0 {
            RouterTally.last = RouterTally(model: hands.name, requests: requests, steps: answers, first: RouterTally.middle(firsts), each: RouterTally.middle(paces), dollars: spent)
            requests = 0
        }
    }
    func resume(after previous: any PhoneCall) { history = (previous as? RouterCall)?.history ?? [] }

    // MARK: From FlightLive

    func arm() {
        guard alive else { return }
        microphone.enabled = true
    }
    func changeView(_ revision: UInt64, after time: Double) { view = revision }
    func fence() {}
    func say(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !words.isEmpty, words.utf8.count <= 4000 else { return false }
        if answered(words) { return true }
        quietAt = now
        begin(words, gate: Gate(open: true))
        return true
    }
    func answer(_ id: UUID, _ yes: Bool) {
        guard asked?.id == id, asked?.yes == nil else { return }
        asked?.yes = yes
    }

    /// While a question waits, a yes or anything as short stays with it. True when it did.
    private func answered(_ words: String) -> Bool {
        guard let open = asked, open.yes == nil else { return false }
        // Opening an app is a request of its own, however short.
        if PhoneMove.instant(words) != nil { return false }
        switch SpokenAnswer.read(words, to: open.question) {
        case .other: return false
        case .no: refusal = words; answer(open.id, false)
        case .yes:
            guard now - remindedAt > 4 else { return true }
            remindedAt = now
            aloud("Tap Allow or Don’t Allow.")
            onRemind?()
        }
        return true
    }
    private var remindedAt = 0.0

    // MARK: Listening

    private func listen(_ heard: RouterEars.Words) {
        let words = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        if let asked, asked.yes == nil {
            guard heard.final else { return }
            // Before anything else, so that a no is never taken for an echo.
            if SpokenAnswer.read(words, to: asked.question) == .no, answered(words) { return }
            if !echoes(words), answered(words) { return }
        }
        if echoes(words) {
            if heard.final { counters["echo", default: 0] += 1; early?.gate.shut(); early = nil }
            return
        }
        if heard.final {
            defer { ahead = nil }
            counters["heard", default: 0] += 1
            #if DEBUG
            timings.append("words \(words)")
            #endif
            quietAt = microphone.lastLoud
            timings.append(String(format: "heard %.2fs after the voice stopped%@", now - quietAt, early?.words == words ? ", already thinking" : ""))
            if !quick.isEmpty, quick == Self.plain(words) {
                quick = ""
            } else if let early, Self.plain(early.words) == Self.plain(words) {
                self.early = nil
                line.moved()
                early.gate.pass()
            } else {
                quick = ""
                early?.gate.shut(); early = nil
                if !instantly(words) { line.moved(); begin(words, gate: Gate(open: true)) }
            }
        } else if work == nil || early != nil, Self.plain(early?.words ?? "") != Self.plain(words) {
            // Still talking: what was started for half a sentence is dropped.
            if let early { early.gate.shut(); self.early = nil; work?.cancel(); work = nil }
            if ahead == nil, work == nil, setup.eager, let app = PhoneMove.opening(words) { open(ahead: app) }
            guard setup.eager, heard.finished >= 0.55, quick != Self.plain(words) else { return }
            quietAt = microphone.lastLoud
            if instantly(words) { quick = Self.plain(words); return }
            let gate = Gate(open: false)
            early = (words, gate)
            begin(words, gate: gate, keep: true)
        }
    }
    /// Replies are read out loud, and the shared microphone hears them too.
    private var spoken = [(words: Set<String>, until: Double)]()
    private func aloud(_ words: String) {
        guard SpeechChoice.aloud else { return }
        let said = Self.words(words)
        spoken.append((Set(said), now + 5 + 0.5 * Double(said.count)))
    }
    private func echoes(_ heard: String) -> Bool {
        spoken.removeAll { $0.until < now }
        let words = Self.words(heard)
        guard words.count >= 2 else { return false }
        return spoken.contains { reply in words.filter(reply.words.contains).count * 4 >= words.count * 3 }
    }
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    private static func plain(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    private func begin(_ words: String, gate: Gate, keep: Bool = false) {
        if !keep { early = nil }
        work?.cancel()
        // Taken now, because the next sentence starts without it.
        let before = work, ahead = ahead
        work = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            guard let self else { return }
            ignored = false
            await serve(words, gate: gate, ahead: ahead)
            if !Task.isCancelled, !ignored { workedAt = now }
            if !Task.isCancelled { work = nil }
        }
    }

    /// "In Safari, look up…" can open Safari before the sentence ends. Opening
    /// an app changes nothing, and a name that isn't an app does nothing.
    private func open(ahead app: String) {
        counters["ahead", default: 0] += 1
        let started = now
        ahead = (app, Task { [weak self] in
            let ok = await self?.deliver([.open(app)]) == true
            if let self { timings.append(String(format: "opened %@ while listening: %@ after %.2fs", app, ok ? "yes" : "no", now - started)) }
            return ok
        })
    }
    /// "Open Maps" or "go home" needs no model. Only a whole sentence counts,
    /// and not as the answer to a question.
    private func instantly(_ words: String) -> Bool {
        guard setup.instant, !line.waiting, let gesture = PhoneMove.instant(words) else { return false }
        counters["instant", default: 0] += 1
        let started = now
        work?.cancel()
        let before = work
        work = Task { [weak self] in
            await before?.value
            guard let self, !Task.isCancelled else { return }
            let ok = await deliver([gesture])
            timings.append(String(format: "instant %@ %.2fs after the voice, took %.2fs", ok ? "done" : "failed", started - quietAt, now - started))
            if ok {
                history.append(["role": "user", "content": "The owner says: " + words + "\n(Mobile Dive already did that by itself.)"])
                history.append(["role": "assistant", "content": "OK."])
                onStep?(.success)
            } else if !Task.isCancelled { await serve(words, gate: Gate(open: true), ahead: nil) }
            if !Task.isCancelled { workedAt = now; work = nil }
        }
        return true
    }
    private var quick = ""

    // MARK: Working

    private struct Outcome { let step: ClaudeStep; let ok: Bool; let note: String }

    private func serve(_ words: String, gate: Gate, ahead: (app: String, done: Task<Bool, Never>)?) async {
        if quietAt == 0 { quietAt = now }
        var opened = ""
        if let ahead, await ahead.done.value { opened = "\n(You already opened \(ahead.app) while they were talking.)" }
        if let question = unanswered {
            unanswered = nil
            opened += "\n(You had asked: “\(question)” The owner did not allow it. Call confirm again before you do that.)"
        }
        let asking = "The owner says: " + words + opened
        let request: [String: Any] = ["role": "user", "content": asking]
        var before = 0.0
        var kept = false, finished = false
        defer {
            // A request the owner talked over is closed, so it isn't taken up again.
            if kept, !finished { history.append(["role": "assistant", "content": "I stopped there, because the owner said something new."]) }
        }
        func keep() { if !kept { kept = true; history.append(request) } }
        var talked = false
        var actedAt: Double?, restarts = 0
        // Since when requests have failed, and since when there is nothing to see.
        var downAt: Double?, blindAt: Double?, strikes = 0
        defer { wait(nil) }
        var turn = -1
        while turn < 49 {
            turn += 1
            guard active, !Task.isCancelled else { return }
            // After one start-over the screen has to rest, or a long animation
            // would cost a request for every frame.
            if turn > 0 || now - changedAt < 0.13 { await settle(since: changedAt - 0.001, least: 0, most: restarts > 0 ? 1.5 : 0.5, rest: restarts > 0 ? 0.22 : 0.12) }
            guard let picture = await picture(after: actedAt) else {
                turn -= 1
                blindAt = blindAt ?? now
                if now - blindAt! > 5 * slack {
                    guard await gate.wait(), active, !Task.isCancelled else { return }
                    keep()
                    finished = true
                    history.append(["role": "assistant", "content": "I couldn't see the screen."])
                    tell("I can’t see your screen. It’s black, or this app hides it. Try from another screen.")
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            blindAt = nil
            let asked = now
            var steps = [ClaudeStep](), outcomes = [Outcome](), text = "", first = 0.0, full = false
            var moved = 0.0, jumped = false, patience = 0.0, over = false
            func act(_ index: Int) async -> Bool {
                guard !steps[index].done else { return true }
                steps[index].done = true
                if first == 0 { first = now; answers += 1 }
                // Nothing touches the phone until the owner has really finished.
                guard await gate.wait(), active, !Task.isCancelled else { return false }
                keep()
                let step = steps[index]
                if outcomes.contains(where: { !$0.ok }) || jumped {
                    outcomes.append(Outcome(step: step, ok: false, note: "Not done yet. Look at the new screen first."))
                    return true
                }
                let result = await carryOut(step, words: words, first: index == 0, moved: &moved, jumped: &jumped, patience: &patience, over: &over)
                guard !Task.isCancelled else { return false }
                outcomes.append(result)
                return true
            }
            let slow = Task { [weak self, hint] in
                try? await Task.sleep(for: .seconds(hint))
                guard !Task.isCancelled, let self, await gate.wait(), !Task.isCancelled else { return }
                wait("Still waiting for \(service.name).")
            }
            defer { slow.cancel() }
            do {
                let left = max(3, min(20, limit - (now - (downAt ?? now))))
                for try await piece in try ask(history + (kept ? [] : [request]) + [picture], watch: restarts == 0, timeout: left) {
                    slow.cancel()
                    wait(nil)
                    switch piece {
                    case .text(let words): text += words
                    case .step(let id, let name):
                        // A new step means the one before is complete.
                        for index in steps.indices { guard await act(index) else { return } }
                        steps.append(ClaudeStep(id: id, name: name))
                    case .arguments(let index, let more):
                        steps[index].arguments += more
                        if steps[index].arguments.hasSuffix("}"), (try? JSONSerialization.jsonObject(with: Data(steps[index].arguments.utf8))) != nil {
                            guard await act(index) else { return }
                        }
                    case .stop(let why): full = why == "max_tokens" || why == "model_context_window_exceeded"
                    }
                }
                for index in steps.indices { guard await act(index) else { return } }
            } catch is CancellationError { return } catch is Moved {
                // The screen went on changing after the picture. Nothing was done yet.
                restarts += 1
                counters["restarted", default: 0] += 1
                actedAt = nil
                continue
            } catch {
                slow.cancel()
                guard active, !Task.isCancelled else { return }
                errors += 1
                strikes += 1
                counters["hands-failed", default: 0] += 1
                let trouble = error as? ClaudeTrouble
                onTrouble?("hands \(trouble?.status ?? (error as NSError).code)")
                if trouble?.declined == true {
                    // Sent again with the next request, it would be declined again.
                    guard await gate.wait(), active, !Task.isCancelled else { return }
                    if kept { history = ClaudeWire.without(asking, in: history) }
                    finished = true
                    tell("\(service == .claude ? "Claude" : "The model") declined that request. Try asking another way.")
                    return
                }
                // Worth asking again. A refused key or used-up credit isn't.
                // Once steps were done, the line was there.
                if steps.isEmpty { downAt = downAt ?? asked }
                if trouble?.again == false || now - (downAt ?? now) >= limit {
                    mayRejoin = false
                    onError?(trouble?.fault ?? .service("Couldn’t reach \(service.name). Check your internet connection.", by: service.name))
                    return
                }
                // Changing from Wi-Fi to cellular takes a few seconds, and so does a busy moment.
                let pause = trouble?.pause(strikes) ?? min(0.3 * Double(strikes), 2)
                if let downAt, now - downAt + pause >= 2 {
                    wait(trouble == nil ? "No answer from the internet. Still trying." : "\(service.name) is busy. Still trying.")
                }
                try? await Task.sleep(for: .seconds(pause))
                // Waiting isn't one of its steps.
                if steps.isEmpty { turn -= 1; continue }
            }
            restarts = 0
            strikes = 0
            downAt = nil
            wait(nil)
            guard await gate.wait(), active, !Task.isCancelled else { return }
            keep()
            let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
            timings.append(String(format: "%@: asked %.2fs after the voice, first step %.2fs, all %.2fs", steps.isEmpty ? "words" : steps.map(\.name).joined(separator: "+"),
                                  asked - quietAt, (first == 0 ? now : first) - asked, now - asked))
            if timings.count > 200 { timings.removeFirst(100) }
            if turn == 0 { requests += 1; firsts.append((first == 0 ? now : first) - quietAt) } else if before > 0 { paces.append((first == 0 ? now : first) - before) }
            before = first == 0 ? now : first
            if steps.isEmpty {
                if full, said.isEmpty {
                    finished = true
                    history.append(["role": "assistant", "content": "I ran out of room to think."])
                    tell("That took too much thinking. Try a smaller request.")
                    return
                }
                // Plain words are an answer too.
                history.append(["role": "assistant", "content": said.isEmpty ? "Done." : said])
                if !said.isEmpty, !talked { tell(said) }
                finished = true
                return
            }
            if outcomes.contains(where: { $0.step.name == "reply" }) { talked = true }
            history += ClaudeWire.turn(said: said, steps: steps, results: Dictionary(outcomes.map { ($0.step.id, ($0.ok, ($0.ok ? "ok. " : "failed. ") + $0.note)) }) { $1 })
            if history.count > 160 { history = ClaudeWire.trimmed(history) }
            // An answer ends the request. A word on the way, sent with other steps, doesn't.
            if over, moved == 0 { finished = true; return }
            if moved > 0 {
                onStep?(outcomes.allSatisfy(\.ok) ? .success : .failed)
                // The model needs about a second, and a screen that is still moving
                // starts it over. So ask early rather than wait for certainty.
                await settle(since: moved, least: jumped ? 0.3 : 0.12, most: jumped ? 2.2 : 1.2)
            }
            if patience > 0 { await change(within: patience) }
            actedAt = moved > 0 ? moved : nil
        }
        finished = true
        tell("That took too many steps, so I stopped.")
    }
    private var waits: String?
    private func wait(_ words: String?) {
        // Said once, however often it is tried.
        guard (words == nil) != (waits == nil) else { return }
        waits = words
        if let words { aloud(words) }
        onWaiting?(words)
    }
    private func tell(_ words: String) {
        line.said(words, question: words.hasSuffix("?"))
        aloud(words)
        onAnswer?(String(words.prefix(2048)))
    }

    private func carryOut(_ step: ClaudeStep, words: String, first: Bool, moved: inout Double, jumped: inout Bool, patience: inout Double, over: inout Bool) async -> Outcome {
        let known = ["tap", "press_and_hold", "scroll", "type_text", "open_app", "press", "drag", "wait", "reply", "confirm", "hang_up", "ignore"].contains(step.name)
        counters[known ? step.name : "other", default: 0] += 1
        func outcome(_ ok: Bool, _ note: String = "") -> Outcome { Outcome(step: step, ok: ok, note: note) }
        switch PhoneMove.read(step.name, step.arguments.isEmpty ? "{}" : step.arguments, size: hands.pixels ? shown?.size ?? (1000, 1000) : (1000, 1000)) {
        case .refused(let why): return outcome(false, why)
        case .ignore: over = true; ignored = true; return outcome(true)
        case .reply(let text):
            tell(text)
            over = true
            return outcome(true, "The owner got it.")
        case .confirm(let question):
            return outcome(true, await consent(question) ? "The owner allows it." : "The owner says no\(refusal.isEmpty ? "" : ": " + refusal). Don't do it.")
        case .hangUp(let quoted):
            if PhoneMove.farewell(quoted, heard: words), line.mayHangUp() { over = true; onHangup?(); return outcome(true) }
            return outcome(false, "The owner didn't ask to end the call.")
        case .look(let seconds): patience = seconds; return outcome(true)
        case .tap(let x, let y):
            #if DEBUG
            timings.append("tap \(step.arguments)")
            #endif
            if let why = outdated(x, y, first: first) { counters["moved", default: 0] += 1; return outcome(false, why) }
            moved = now
            return await deliver([.tap(x, y)]) ? outcome(true) : outcome(false, "The tap didn't arrive.")
        case .hold(let x, let y, let seconds):
            if let why = outdated(x, y, first: first) { counters["moved", default: 0] += 1; return outcome(false, why) }
            moved = now
            return await deliver([.hold(x, y, seconds)]) ? outcome(true) : outcome(false, "It didn't arrive.")
        case .taps(let points):
            for (index, point) in points.enumerated() {
                if let why = outdated(point.x, point.y, first: first && index == 0) {
                    counters["moved", default: 0] += 1
                    return outcome(false, index == 0 ? why : "Only the first \(index) taps were done. " + why)
                }
                moved = now
                guard await deliver([.tap(point.x, point.y)]) else { return outcome(false, "Only the first \(index) taps arrived.") }
            }
            return outcome(true)
        case .gestures(let gestures):
            var at = now
            if gestures.contains(where: \.navigation) { jumped = true }
            let ok = await deliver(gestures) { at = $0 }
            moved = at
            return ok ? outcome(true) : outcome(false, step.name == "open_app" ? "No app opened under that name. Try search." : "It didn't arrive.")
        }
    }

    private func deliver(_ gestures: [Gesture], each: (Double) -> Void = { _ in }) async -> Bool {
        for gesture in gestures {
            // Nothing was sent yet, so waiting for a repair is safe.
            if !gesture.navigation {
                let limit = now + 6
                while alive, clear?() == false, now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
            }
            each(now)
            guard gesture.valid, alive, !Task.isCancelled, let perform else { return false }
            guard (try? await perform(gesture)) == true else { counters["undelivered", default: 0] += 1; return false }
        }
        return true
    }

    /// A tap was chosen on one picture. If that part of the screen looks
    /// different now, the tap would land on something else.
    private func outdated(_ x: Double, _ y: Double, first: Bool) -> String? {
        guard let shown, let current = capture?.latestFrame else { return "There is no picture of the screen yet." }
        if shown.view != view { return "Another app or page came to the front. Look at the new screen." }
        guard !excused, let change = ScreenPatch.change(shown.image, current, x: x, y: y) else { excused = false; return nil }
        // A pressed key lights up for a moment, so later taps allow for more.
        guard change > (first ? 34 : 70) else { return nil }
        // Something that keeps moving can't block the same tap twice.
        excused = true
        return "The screen changed there before the tap. Look at the new screen."
    }

    private func consent(_ question: String) async -> Bool {
        let request = OwnerAsk(["text": question])
        asked = (request.id, nil, question)
        refusal = ""
        remindedAt = 0
        aloud("Is this OK? " + question)
        defer {
            if asked?.yes == nil, Task.isCancelled { unanswered = question }
            asked = nil
            onAsked?(request)
        }
        guard await onAsk?(request) == true else { return false }
        let end = now + 90
        while asked?.yes == nil, now < end, active, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
        return asked?.yes == true && active
    }

    // MARK: Screen

    private func follow() async {
        guard let capture, capture.lastFrameAt != seenAt, let image = capture.latestFrame else { return }
        let at = capture.lastFrameAt, before = seen
        seenAt = at
        let next = await Task.detached(priority: .userInitiated) { ScreenPatch.outline(image) }.value
        guard !next.isEmpty else { return }
        // The screen arrives, even while nobody asks for anything.
        onFrame?()
        // iOS draws a pulsing dot while the screen is shared, so a new frame alone says nothing.
        if ScreenPatch.differs(before, next) { changedAt = at; seen = next }
    }
    private func settle(since: Double, least: Double, most: Double, rest: Double = 0.12) async {
        while active, !Task.isCancelled {
            let spent = now - since
            if spent >= most * slack { return }
            // A frame from before the step says nothing about after it.
            let still = now - changedAt >= rest && seenAt > since
            // Nothing moved at all: it may only be slow to start.
            if spent >= least, still, changedAt >= since || spent >= least + 0.25 { return }
            try? await Task.sleep(for: .milliseconds(12))
        }
    }
    /// Waits for a loading page to show something new.
    private func change(within seconds: Double) async {
        let start = now
        while active, !Task.isCancelled, now - start < seconds {
            if changedAt > start { await settle(since: changedAt, least: 0.15, most: 1); return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
    /// `step` is when the last step was sent, if the picture is to show its result.
    private func picture(after step: Double? = nil) async -> [String: Any]? {
        guard let capture, let image = capture.latestFrame, ScreenFrame.hasContrast(image) else { return nil }
        let view = view, side = setup.tuning.side ?? 1024
        guard let photo = await Task.detached(priority: .userInitiated, operation: { ScreenPatch.photo(image, tall: side) }).value else { return nil }
        shown = (image, view, (Double(photo.width), Double(photo.height)))
        counters["pictures", default: 0] += 1
        return ClaudeWire.photo(photo.data, words: (hands.pixels ? "The screen now, \(photo.width) by \(photo.height) pixels" : "The screen now")
            + (step.map { changedAt < $0 } == true ? ". Nothing on it changed since your last step, so it may still be loading:" : ":"))
    }

    // MARK: Model

    private(set) var spent = 0.0

    /// The screen changed after the picture, before the first step was chosen.
    private struct Moved: Error {}

    /// With `watch`, a screen that moves on ends this with `Moved`, so a new
    /// picture can go out at once instead of an answer to an old one.
    private func ask(_ messages: [[String: Any]], watch: Bool, timeout: Double) throws -> AsyncThrowingStream<ClaudePiece, Error> {
        // The key was read for this service, so a test's own model has to match it.
        guard hands.service == service else { throw ClaudeTrouble(status: 404, type: "", service: service) }
        var request = try setup.request(messages, hands: hands, folds: capture?.pose?.folds == true, key: key, timeout: timeout)
        request.networkServiceType = .responsiveData
        let looked = seen, started = now, sent = request, http = http, model = hands.id, service = service
        #if DEBUG
        let meter = Meter { [weak self] note in Task { @MainActor in self?.timings.append(note) } }
        #else
        let meter: Meter? = nil
        #endif
        return AsyncThrowingStream { feed in
            var chosen = false
            let reader = Task { @MainActor [weak self] in
                do {
                    // Asked once. A second copy could answer sooner, and both would be billed.
                    let (bytes, response) = try await http.bytes(for: sent, delegate: meter)
                    let answer = response as? HTTPURLResponse
                    guard answer?.statusCode == 200 else {
                        var reply = Data()
                        for try await byte in bytes { reply.append(byte); if reply.count > 4000 { break } }
                        #if DEBUG
                        self?.timings.append("HTTP \(answer?.statusCode ?? 0) " + String(decoding: reply.prefix(600), as: UTF8.self))
                        #endif
                        throw ClaudeTrouble(status: answer?.statusCode ?? 0, body: reply, wait: answer?.value(forHTTPHeaderField: "retry-after"), service: service)
                    }
                    var answered = service.reader(model)
                    for try await line in bytes.lines {
                        let before = answered.dollars
                        defer { self?.spent += answered.dollars - before }
                        for piece in try answered.pieces(line) {
                            chosen = true
                            feed.yield(piece)
                        }
                    }
                    guard answered.ended else { throw URLError(.networkConnectionLost) }
                    feed.finish()
                } catch { feed.finish(throwing: error) }
            }
            let guardian = Task { @MainActor [weak self] in
                while watch, !chosen, !Task.isCancelled, let self {
                    if changedAt > started - 0.05, now - changedAt >= 0.09, ScreenPatch.differs(looked, seen) { feed.finish(throwing: Moved()); return }
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            feed.onTermination = { _ in reader.cancel(); guardian.cancel() }
        }
    }
    /// Opens the connection before the first request needs it.
    private func warm() {
        let request = service.hello(key: key, timeout: 8)
        let http = http
        Task.detached { _ = try? await http.data(for: request) }
    }
}
extension ClaudeTrouble {
    var fault: FlightFault {
        account ? .account(message, at: service.name) : FlightFault.service(message, by: service.name).traced("HTTP \(status) \(type)")
    }
}

/// Where a request's time goes, in development builds: connecting, sending the
/// picture, or waiting for the model.
final class Meter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let note: (String) -> Void
    init(_ note: @escaping (String) -> Void) { self.note = note }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last, let start = last.fetchStartDate else { return }
        func at(_ date: Date?) -> String { date.map { String(format: "%.2f", $0.timeIntervalSince(start)) } ?? "–" }
        note("net \(last.networkProtocolName ?? "?") \(last.isReusedConnection ? "reused" : "new") begun \(at(last.requestStartDate)) sent \(at(last.requestEndDate)) answer \(at(last.responseStartDate)) \(last.countOfRequestBodyBytesSent / 1000) KB")
    }
}

/// Holds back the first step until its owner has really finished talking.
@MainActor final class Gate {
    private var state: Bool?
    private var waiting = [CheckedContinuation<Bool, Never>]()
    init(open: Bool) { state = open ? true : nil }
    func pass() { end(true) }
    func shut() { end(false) }
    private func end(_ value: Bool) {
        guard state == nil else { return }
        state = value
        waiting.forEach { $0.resume(returning: value) }
        waiting.removeAll()
    }
    func wait() async -> Bool {
        if let state { return state }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
