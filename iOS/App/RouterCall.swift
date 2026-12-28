import CoreGraphics
import Foundation

/// A call without one live model. Streaming speech recognition listens, and a
/// fast vision model does the steps. Both run through the owner's OpenRouter
/// account. Each step sees only the newest screen, so an old one can't mislead it.
/// With `here`, both run on this phone instead and nothing leaves it.
@MainActor final class RouterCall: PhoneCall {
    private let microphone = LiveVoice(rate: 16_000)
    var voice: any VoiceInput { microphone }
    private(set) var counters = [String: Int]()
    private(set) var errors = 0
    private(set) var mayRejoin = true
    let setup: RouterSetup
    /// Tests switch it during a call.
    var hands: RouterModel
    init(setup: RouterSetup) { self.setup = setup; hands = setup.fitted; here = nil }
    /// The model on this phone, and what it was asked to do.
    private let here: PhoneMind?
    private var trail = MindTrail()
    init(here: PhoneMind) {
        self.here = here
        setup = RouterSetup(hands: RouterModel(id: "phone", name: "Sico-GUI 4B", maker: "Microsoft", pixels: false))
        hands = setup.hands
        here.wake()
    }

    var valid: (() -> Bool)?
    var clear: (() -> Bool)?
    var perform: ((Gesture) async throws -> Bool)?
    var onConnected: (() async throws -> Void)?
    var onAnswer: ((String) -> Void)?
    var onAsk: ((OwnerAsk) async -> Bool)?
    /// The names that the app in front gives its controls.
    var controls: (() async -> ControlNames?)?
    var onAsked: ((OwnerAsk) -> Void)?
    var onStep: ((SessionStep) -> Void)?
    var onFrame: (() -> Void)?
    var onError: ((FlightFault?) -> Void)?
    var onHangup: (() -> Void)?
    var onTrouble: ((String) -> Void)?
    /// What it is doing, for the Dynamic Island.
    var onStage: ((CallStage) -> Void)?

    private var key = ""
    private var capture: PhoneCapture?
    private var ears: (any CallEars)?
    private var active = false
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
    private var pump: Task<Void, Never>?
    private var line = CallLine()
    private var asked: (id: UUID, yes: Bool?)?

    /// Everything said and done, in words. Pictures are never kept.
    private(set) var history = [[String: Any]]()
    private var work: Task<Void, Never>?
    private var workedAt = 0.0, ignored = false, strikes = 0
    /// Speech that wasn't meant for it doesn't count.
    var busyAt: Double { work == nil ? workedAt : now }
    /// A request that started before the owner's pause was long enough to be sure.
    private var early: (words: String, gate: Gate)?
    private(set) var timings = [String]()
    private func note(_ words: String) {
        timings.append(words)
        if here != nil { MindLog.add(words) }
    }
    private var quietAt = 0.0
    private var firsts = [Double](), paces = [Double](), answers = 0, requests = 0
    /// An app its owner named while still talking.
    private var ahead: (app: String, done: Task<Bool, Never>)?

    // MARK: Line

    func connect(account: GlideAccount, capture: PhoneCapture, earlier: String?) async throws {
        if here == nil {
            guard let key = RouterVault.read() else { throw GlideError.account("Connect OpenRouter first.") }
            self.key = key
        }
        self.capture = capture
        history.removeAll { $0["role"] as? String == "system" }
        var greeted = false, failures = 0
        // Only listening needs a lasting line. If it drops, the work goes on.
        while !closed {
            let ears: any CallEars = here == nil ? RouterEars(key: key, model: setup.ears) : PhoneEars()
            self.ears = ears
            do {
                try await ears.open()
                // Ended meanwhile. iOS allows only one of these, so one left
                // open would keep the next call from hearing anything.
                if closed { ears.close(); return }
                failures = 0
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
            } catch {
                ears.close()
                if !active, greeted { return }
                if error is CancellationError || error is GlideError { throw error }
                failures += 1
                errors += 1
                if let fault = error as? FlightFault {
                    if !greeted || failures > 4 { mayRejoin = ears.mayRetry; throw fault }
                } else if !greeted, failures > (here == nil ? 1 : 6) {
                    let code = error as NSError
                    throw (here == nil ? FlightFault.service("Couldn’t reach OpenRouter.", by: "OpenRouter") : .session("Speech recognition on this iPhone didn’t start."))
                        .traced("\(code.domain) \(code.code)")
                }
                if here != nil { note("ears failed: \(error)") }
                onTrouble?("ears \(failures)")
                try await Task.sleep(for: .milliseconds(200 * failures * failures))
            }
        }
    }

    private var closed = false
    func close() {
        closed = true
        active = false
        microphone.stop()
        pump?.cancel(); pump = nil
        rest?.cancel(); rest = nil
        work?.cancel(); work = nil
        early?.gate.shut(); early = nil
        ears?.close(); ears = nil
        capture = nil
        shown = nil
        http.invalidateAndCancel()
        if here != nil {
            func middle(_ values: [Double]) -> String { RouterTally.middle(values).map { String(format: "%.1f s", $0) } ?? "–" }
            MindLog.ended("\(requests) requests, \(answers) steps, voice to first step \(middle(firsts)), step to step \(middle(paces)), \(errors) errors · \(counters.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) · \(MindLog.vitals())")
        } else if requests > 0 {
            RouterTally.last = RouterTally(model: hands.name, requests: requests, steps: answers, first: RouterTally.middle(firsts), each: RouterTally.middle(paces), dollars: spent)
            requests = 0
        }
    }
    func resume(after previous: any PhoneCall) {
        guard let previous = previous as? RouterCall else { return }
        history = previous.history
        trail = previous.trail
    }

    // MARK: From FlightLive

    func arm() {
        guard alive else { return }
        microphone.enabled = true
        if work == nil { idle() }
    }

    // MARK: Dynamic Island

    private var stage = CallStage()
    private var rest: Task<Void, Never>?
    /// How long the last answers took, quick ones and slow ones.
    private var spans = [false: [Double](), true: [Double]()]
    private func show(_ kind: CallStage.Kind, _ words: String? = nil, lasts: Double? = nil) {
        stage.turn(kind, words, lasts: lasts, at: Date())
        rest?.cancel(); rest = nil
        onStage?(stage)
        // Nothing follows these by itself.
        guard kind.ended || kind == .hearing || kind == .loading else { return }
        rest = Task { [weak self] in
            if kind != .loading { try? await Task.sleep(for: .seconds(kind.ended ? 6 : 4)) }
            let since = self?.here?.mending
            while kind == .loading, self?.here?.awake == false, self?.here?.again == nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if let self, here?.mending != since, !Task.isCancelled { load(); return }
            }
            guard let self, !Task.isCancelled, active else { return }
            if work == nil { idle() } else if kind == .loading, here?.again == nil { think() }
        }
    }
    private func idle() { if let here, !here.awake, here.again == nil { load() } else { show(.listening) } }
    private static let repairing = "Repairing the AI"
    private func load() {
        guard let since = here?.mending else { show(.loading, stage.detail == Self.repairing ? "" : nil, lasts: 8); return }
        show(.loading, Self.repairing, lasts: max(5, PhoneMind.mend + since.timeIntervalSinceNow))
    }
    private func think(slowly: Bool = false) {
        if let here, !here.awake { load(); return }
        let usual = RouterTally.middle(Array((spans[slowly] ?? []).suffix(5)))
        show(.thinking, slowly ? "Making sure" : stage.detail == Self.repairing ? "" : nil, lasts: usual ?? (here == nil ? 1.2 : slowly ? 9 : 3))
    }
    func changeView(_ revision: UInt64, after time: Double) { view = revision }
    func fence() { shown = nil; glanced = nil; excused = false }
    func say(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !words.isEmpty, words.utf8.count <= 4000 else { return false }
        quietAt = now
        goesOn = false
        if here != nil { note("typed “\(words)”"); if ordered(words) { return true } }
        begin(words, gate: Gate(open: true))
        return true
    }
    func answer(_ id: UUID, _ yes: Bool) {
        guard asked?.id == id, asked?.yes == nil else { return }
        asked?.yes = yes
        if here != nil { note("the owner said \(yes ? "yes" : "no")") }
    }

    // MARK: Listening

    private func listen(_ heard: RouterEars.Words) {
        var words = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        if echoes(words) {
            if heard.final { counters["echo", default: 0] += 1; early?.gate.shut(); early = nil }
            return
        }
        if heard.final {
            defer { ahead = nil }
            counters["heard", default: 0] += 1
            #if DEBUG
            if here == nil { note("words \(words)") }
            #endif
            quietAt = microphone.lastLoud
            if here != nil {
                note("heard “\(words)”")
                heardAt = 0
                guard let wanted = wanted(words) else {
                    if stage.kind == .hearing { idle() }
                    return
                }
                words = wanted
            }
            note(String(format: "heard %.2fs after the voice stopped%@", now - quietAt, early?.words == words ? ", already thinking" : ""))
            // Case and punctuation can change what should be typed.
            if let early, early.words == words {
                self.early = nil
                line.moved()
                early.gate.pass()
            } else {
                early?.gate.shut(); early = nil
                if !instantly(words) { line.moved(); begin(words, gate: Gate(open: true)) }
            }
            return
        }
        if here != nil { heardAt = now; glance() }
        if work == nil, stage.kind != .hearing || now - hearingAt > 2 { hearingAt = now; show(.hearing) }
        if work == nil || early != nil, early?.words != words {
            // Still talking: what was started for half a sentence is dropped.
            if let early { early.gate.shut(); self.early = nil; work?.cancel(); work = nil }
            if ahead == nil, work == nil, setup.eager, let app = PhoneMove.opening(words) { open(ahead: app) }
            guard setup.eager, heard.finished >= 0.55 else { return }
            // Instant commands bypass the model's gate. Wait for the final
            // transcript before typing, submitting, scrolling or going Home.
            if setup.instant, !line.waiting, PhoneMove.instant(words) != nil { return }
            quietAt = microphone.lastLoud
            let gate = Gate(open: false)
            early = (words, gate)
            begin(words, gate: gate, keep: true)
        }
    }
    /// What to do now, or nil if that wasn't a request. The model on this phone
    /// takes every word it gets for one, so half sentences and voices from the
    /// room ended what it was doing.
    private func wanted(_ words: String) -> String? {
        goesOn = false
        if ordered(words) { scrap = nil; return nil }
        // An answer can be anything.
        if line.waiting { scrap = nil; return words }
        guard english else { return work != nil && words.split(separator: " ").count < 2 ? nil : words }
        let words = OwnerWords.core(OwnerWords.mend(words))
        let busy = work != nil
        // "Do 96 times 159" was taken for no request, and now they say "you do it".
        if !busy, let scrap, now - scrap.at < 60, OwnerWords.insists(words) { self.scrap = nil; note("so “\(scrap.words)”"); return scrap.words }
        // Quiet voices are written down too, long after anything was loud.
        let since = now - microphone.lastLoud, near = since < 2.2
        var kind = OwnerWords.kind(words, busy: busy), whole = words
        if kind == .more {
            // "…and turn on Bluetooth" goes with the request before it.
            let on = ["and", "also", "then"].contains(OwnerWords.plain(words).first ?? "")
            kind = on && since < 3.5 || near && now - doing.at < 6 ? .request : .scrap
            if kind == .request { whole = doing.words + " " + words; goesOn = trail.count > 0 }
        } else if kind == .scrap, near, let scrap, now - scrap.at < 4 {
            let both = scrap.words + " " + words
            if OwnerWords.kind(both, busy: busy) == .request { kind = .request; whole = both }
        }
        // "Open Apple" … "dot com".
        if kind == .scrap, near, now - doing.at < 4, WebPlace.asked(doing.words + " " + words) != nil { kind = .request; whole = doing.words + " " + words }
        guard kind == .request else {
            note("left alone, not a request")
            counters["scrap", default: 0] += 1
            scrap = (words, now)
            return nil
        }
        scrap = nil
        return whole
    }
    /// The screen as it was when the owner began to talk. The model reads it
    /// before they are done, which saves half of the first step.
    private var glanced: (image: CGImage, changed: Double)?
    private func glance() {
        guard let here, work == nil, glanced?.changed != changedAt, now - changedAt > 0.3, let image = capture?.latestFrame, ScreenFrame.hasContrast(image) else { return }
        glanced = (image, changedAt)
        here.look(image)
    }
    private var scrap: (words: String, at: Double)?
    private var goesOn = false
    private var doing = (words: "", at: 0.0)
    private let english = Locale.current.language.languageCode == .english
    private var hearingAt = 0.0
    /// When words last came in that aren't a sentence yet.
    private var heardAt = 0.0
    /// The owner is in the middle of a sentence, which may be "No, not that one."
    private func hush() async {
        let end = now + 1.5
        while active, !Task.isCancelled, now < end, now - heardAt < 0.9 { try? await Task.sleep(for: .milliseconds(30)) }
    }

    /// "Stop" and "hang up" are about the call. The model on this phone knows
    /// nothing of calls, so they don't get that far.
    private func ordered(_ words: String) -> Bool {
        switch MindTrail.reads(words) {
        case .request: return false
        case .takenBack:
            guard work != nil else { return true }
            fallthrough
        case .stop:
            guard work != nil else { return false }
            work?.cancel()
            work = nil
            workedAt = now
            line.moved()
            tell("Stopped.")
            show(.stopped, "")
        case .hangUp:
            guard line.mayHangUp() else { return false }
            onHangup?()
        }
        return true
    }
    /// Replies are read out loud, and the shared microphone hears them too.
    private var spoken = [(words: Set<String>, until: Double)]()
    private func echoes(_ heard: String) -> Bool {
        spoken.removeAll { $0.until < now }
        let words = Self.words(heard)
        guard words.count >= 2 else { return false }
        return spoken.contains { reply in words.filter(reply.words.contains).count * 4 >= words.count * 3 }
    }
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private func begin(_ words: String, gate: Gate, keep: Bool = false) {
        if !keep { early?.gate.shut(); early = nil }
        doing = (words, now)
        announce(words)
        work?.cancel()
        let before = work, ahead = ahead
        work = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            guard let self else { return }
            ignored = false
            await serve(words, gate: gate, ahead: ahead)
            if !Task.isCancelled, !ignored { workedAt = now }
            if !Task.isCancelled { work = nil; settled() }
        }
    }
    private func announce(_ words: String) {
        said = ""
        logged = ""
        stage.begin(words, at: Date())
        rest?.cancel(); rest = nil
        onStage?(stage)
    }
    private func settled() {
        if ignored { idle(); return }
        let failed = ["I couldn’t", "I’m stuck", "That took too many"].contains(where: said.hasPrefix)
        show(failed ? .stopped : .done, said.isEmpty ? nil : said)
    }
    /// What it answered to this request.
    private var said = ""

    /// "In Safari, look up…" can open Safari before the sentence ends. Opening
    /// an app changes nothing, and a name that isn't an app does nothing.
    private func open(ahead app: String) {
        counters["ahead", default: 0] += 1
        let started = now
        ahead = (app, Task { [weak self] in
            let ok = await self?.deliver([WebPlace.address(app).map(Gesture.page) ?? .open(app)]) == true
            if let self { note(String(format: "opened %@ while listening: %@ after %.2fs", app, ok ? "yes" : "no", now - started)) }
            return ok
        })
    }
    /// "Open Maps" or "go home" needs no model. Only a whole sentence counts,
    /// and not as the answer to a question.
    private func instantly(_ words: String) -> Bool {
        guard setup.instant, !line.waiting, let gestures = PhoneMove.instant(words) else { return false }
        // Calculator takes no keyboard.
        if here != nil, calculator, gestures.contains(where: \.types) { return false }
        counters["instant", default: 0] += 1
        doing = (words, now)
        announce(words)
        show(gestures.contains(where: \.types) ? .type : .open)
        let started = now
        work?.cancel()
        let before = work
        work = Task { [weak self] in
            await before?.value
            guard let self, !Task.isCancelled else { return }
            let sent = now
            var ok = await deliver(gestures)
            guard !Task.isCancelled else { return }
            // Text may already have appeared during a long delivery.
            if ok, gestures.contains(where: \.types), !gestures.contains(.enter) {
                if changedAt < sent { await change(within: 0.8) }
                ok = changedAt >= sent
            }
            guard !Task.isCancelled else { return }
            note(String(format: "instant %@ %.2fs after the voice, took %.2fs", ok ? "done" : "failed", started - quietAt, now - started))
            if ok {
                history.append(["role": "user", "content": "The owner says: " + words + "\n(Mobile Dive already did that by itself.)"])
                history.append(["role": "assistant", "content": "OK."])
                onStep?(.success)
            } else if gestures.contains(where: \.types) {
                // A failed receipt can mean partial delivery. Re-running the
                // original request risks duplicating text or submitting twice.
                onStep?(.failed)
                tell("I couldn’t verify the input. Check the field before trying again.")
            } else { await serve(words, gate: Gate(open: true)) }
            if !Task.isCancelled { workedAt = now; work = nil; settled() }
        }
        return true
    }

    // MARK: Working

    private struct Step { var id = ""; var name = ""; var arguments = ""; var done = false }
    private struct Outcome { let step: Step; let ok: Bool; let note: String }

    private func serve(_ words: String, gate: Gate, ahead: (app: String, done: Task<Bool, Never>)? = nil) async {
        if quietAt == 0 { quietAt = now }
        here?.wake()
        var opened = ""
        if let ahead, await ahead.done.value { opened = "\n(You already opened \(ahead.app) while they were talking.)" }
        let request: [String: Any] = ["role": "user", "content": "The owner says: " + words + opened]
        var place: String?
        var parts = [String]()
        if here != nil, english, !goesOn, !line.waiting, let chain = Direct.chain(words, calculator: calculator) {
            guard await gate.wait() else { return }
            for (index, part) in chain.enumerated() {
                guard active, !Task.isCancelled else { return }
                if let way = part.way {
                    let went = await go(way, patient: index > 0)
                    // Its owner said no to this part, so the rest is off too.
                    if case .left = went { trail.begin(words, opened: nil, now: now); trail.end(answered, now: now); return }
                    guard case .done = went else { break }
                } else if index > 0 || opened.isEmpty, let gestures = PhoneMove.instant(part.words) {
                    let sent = now
                    guard await deliver(gestures) else { break }
                    await settle(since: sent, least: 0.3, most: 2.2)
                }
                parts.append(part.words)
            }
            guard active, !Task.isCancelled else { return }
            note("without the model: \(parts.count) of \(chain.count) parts")
            if parts.count == chain.count {
                trail.begin(words, opened: nil, now: now)
                trail.end(answered.isEmpty ? "Done." : answered, now: now)
                onStep?(.success)
                return
            }
        } else if here != nil, english, !goesOn, !line.waiting, opened.isEmpty, let way = Direct.read(words, calculator: calculator) {
            guard await gate.wait() else { return }
            switch await go(way) {
            case .done, .left: trail.begin(words, opened: nil, now: now); trail.end(answered.isEmpty ? "Done." : answered, now: now); return
            case .part(let page): place = page
            case .no: break
            }
            guard active, !Task.isCancelled else { return }
        }
        if here != nil, goesOn {
            goesOn = false
            trail.goOn(words)
        } else if here != nil {
            var first = place ?? (opened.isEmpty ? nil : ahead?.app)
            // Not opened while they were talking. Finding it on a picture takes seconds.
            if first == nil, parts.isEmpty, let app = PhoneMove.opening(words) {
                guard await gate.wait() else { return }
                let sent = now
                if await deliver([WebPlace.address(app).map(Gesture.page) ?? .open(app)]) { first = app; await settle(since: sent, least: 0.3, most: 2.2) }
            }
            let safari = first?.lowercased() == "safari"
            if safari || first == nil && browsing, parts.isEmpty, english, !line.waiting, let page = WebPlace.lookup(words, browser: safari || front == "safari") {
                guard await gate.wait() else { return }
                show(.open, WebPlace.name(page))
                let sent = now
                if await deliver([.page(page)]) { first = page; counters["looked-up", default: 0] += 1; await settle(since: sent, least: 0.5, most: 3) }
            }
            guard active, !Task.isCancelled else { return }
            flipped = nil
            trail.begin(words, opened: first.map(WebPlace.name), refers: english ? OwnerWords.refers(words) : words.split(separator: " ").count <= 6, now: now)
            trail.already(parts) }
        var before = 0.0
        var kept = false, finished = false
        defer {
            // A request the owner talked over is closed, so it isn't taken up again.
            if kept, !finished { history.append(["role": "assistant", "content": "I stopped there, because the owner said something new."]) }
        }
        func keep() { if !kept { kept = true; history.append(request) } }
        var talked = false
        var actedAt: Double?, restarts = 0
        for turn in 0..<50 {
            guard active, !Task.isCancelled else { return }
            // After one start-over the screen has to rest, or a long animation
            // would cost a request for every frame.
            if turn > 0 || now - changedAt < 0.13 { await settle(since: changedAt - 0.001, least: 0, most: restarts > 0 ? 1.5 : 0.5, rest: restarts > 0 ? 0.22 : 0.12) }
            // A repair takes a minute or two. The picture is taken after it.
            if here?.loading == true { think() }
            while let here, here.loading {
                // As long as the first time. The call goes on without it.
                if let left = here.left {
                    finished = true
                    tell("iOS is setting up the AI again, about \(left) more minutes. I can still open apps, scroll, type and do sums.")
                    trail.end(answered, now: now)
                    return
                }
                if here.mending != nil, !repairTold {
                    repairTold = true
                    tell("I’m repairing the AI. This takes about a minute.")
                    answered = ""
                }
                try? await Task.sleep(for: .milliseconds(300))
                guard active, !Task.isCancelled else { return }
            }
            guard let picture = await picture(after: actedAt) else { try? await Task.sleep(for: .milliseconds(100)); continue }
            if restarts == 0 { stage.step += 1 }
            think()
            let asked = now
            var steps = [Step](), outcomes = [Outcome](), text = "", first = 0.0
            var moved = 0.0, needsPicture = false, patience = 0.0, over = false
            func act(_ index: Int) async -> Bool {
                guard !steps[index].done else { return true }
                steps[index].done = true
                if first == 0 { first = now; answers += 1 }
                // Nothing touches the phone until the owner has really finished.
                guard await gate.wait(), active, !Task.isCancelled else { return false }
                keep()
                let step = steps[index]
                if outcomes.contains(where: { !$0.ok }) || needsPicture || shown?.view != view {
                    outcomes.append(Outcome(step: step, ok: false, note: "Not done yet. Look at the new screen first."))
                    return true
                }
                let result = await carryOut(step, words: words, first: index == 0, moved: &moved, needsPicture: &needsPicture, patience: &patience, over: &over)
                guard !Task.isCancelled else { return false }
                outcomes.append(result)
                return true
            }
            do {
                for try await piece in try (here != nil ? askHere(watch: restarts == 0) : ask(history + (kept ? [] : [request]) + [picture], watch: restarts == 0)) {
                    if let words = piece.text { text += words }
                    for call in piece.calls {
                        // Reject a missing or invalid slot before indexing or allocating.
                        guard (0...steps.count).contains(call.index), call.index < 128 else { throw Refusal(status: 502) }
                        if call.index == steps.count { steps.append(Step()) }
                        // A new step means the one before is complete.
                        for index in 0..<call.index { guard await act(index) else { return } }
                        if let id = call.id, !id.isEmpty { steps[call.index].id = id }
                        steps[call.index].name += call.name ?? ""
                        steps[call.index].arguments += call.arguments ?? ""
                        if steps[call.index].arguments.hasSuffix("}"),
                           (try? JSONSerialization.jsonObject(with: Data(steps[call.index].arguments.utf8))) != nil {
                            guard await act(call.index) else { return }
                        }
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
                guard active, !Task.isCancelled else { return }
                errors += 1
                strikes += 1
                counters["hands-failed", default: 0] += 1
                if here != nil {
                    note("step failed: \(error) · \(MindLog.vitals())")
                    let gone = error is PhoneMind.Unprepared || error is PhoneMind.Jam
                    if !gone, strikes == 3, let here {
                        // Loaded anew, it gets one more chance.
                        here.sleep()
                        here.wake()
                    } else if gone || strikes > 4 {
                        // The call goes on. Much of it needs no model.
                        finished = true
                        tell(error is PhoneMind.Jam ? "The AI didn’t load. Restart this iPhone, then call again. I can still open apps, scroll, type and do sums." : gone ? "The AI isn’t set up. Open Mobile Dive, Settings, Your AI. I can still open apps, scroll, type and do sums." : "The AI stopped working on that. Please ask again.")
                        trail.end(answered, now: now)
                        onStep?(.failed)
                        return
                    }
                }
                let refusal = error as? Refusal
                onTrouble?("hands \(refusal?.status ?? (error as NSError).code)")
                // Worth asking again. A refused key or used-up credit isn't.
                if let refusal, [401, 402, 403].contains(refusal.status) || strikes > 8 { mayRejoin = false; onError?(refusal.fault); return }
                try? await Task.sleep(for: .milliseconds(300))
                if steps.isEmpty { continue }
            }
            restarts = 0
            strikes = 0
            if here == nil { spans[false]?.append(now - asked) }
            guard await gate.wait(), active, !Task.isCancelled else { return }
            keep()
            let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
            note(String(format: "%@: asked %.2fs after the voice, first step %.2fs, all %.2fs", steps.isEmpty ? "words" : steps.map(\.name).joined(separator: "+"),
                                  asked - quietAt, (first == 0 ? now : first) - asked, now - asked))
            if timings.count > 200 { timings.removeFirst(100) }
            if turn == 0 { requests += 1; firsts.append((first == 0 ? now : first) - quietAt) } else if before > 0 { paces.append((first == 0 ? now : first) - before) }
            before = first == 0 ? now : first
            if steps.isEmpty {
                // An empty stream has no evidence of completion.
                guard !said.isEmpty else {
                    if turn == 0 { continue }
                    tell("I couldn’t get a response. Please ask again.")
                    onStep?(.failed)
                    finished = true
                    return
                }
                history.append(["role": "assistant", "content": said])
                if !talked { tell(said) }
                finished = true
                return
            }
            if here != nil, let choice {
                let result = outcomes.first
                trail.did(choice, trouble: result?.ok == false ? result?.note : nil)
                note("step \(trail.count): \(steps[0].name) \(steps[0].arguments) \(result?.ok == true ? "ok" : "FAILED") \(result?.note ?? "")")
            }
            history.append(["role": "assistant", "content": said, "tool_calls": steps.map {
                ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments.isEmpty ? "{}" : $0.arguments]] as [String: Any]
            }])
            for outcome in outcomes {
                if outcome.step.name == "reply" { talked = true }
                history.append(["role": "tool", "tool_call_id": outcome.step.id, "content": (outcome.ok ? "ok. " : "failed. ") + outcome.note])
            }
            if history.count > 160 { trim() }
            // An answer ends the request. A word on the way, sent with other steps, doesn't.
            if over, moved == 0 { finished = true; trail.end(answered, now: now); return }
            if here != nil, trail.stuck {
                let page = browsing ? trail.rescue() : nil
                note("going in circles" + (page.map { ", so to \(WebPlace.name($0))" } ?? ""))
                counters["circles", default: 0] += 1
                let sent = now
                if let page, await deliver([.page(page)]) {
                    show(.open, WebPlace.name(page))
                    await settle(since: sent, least: 0.5, most: 3)
                    actedAt = nil
                    continue
                }
                guard active, !Task.isCancelled else { return }
                finished = true
                tell("I’m stuck here. Tell me what to do next.")
                trail.end(answered, now: now)
                return
            }
            if moved > 0 {
                onStep?(outcomes.allSatisfy(\.ok) ? .success : .failed)
                // The model needs about a second, and a screen that is still moving
                // starts it over. So ask early rather than wait for certainty.
                // A link on a web page takes half a second or more to show anything. The
                // model on this phone needs five to find out that nothing happened.
                await settle(since: moved, least: needsPicture ? 0.3 : 0.12, most: needsPicture ? 2.2 : here == nil ? 1.2 : 1.9, slow: here == nil ? 0.25 : 1.3)
            }
            if here != nil, moved > 0, trail.single || trail.arrived, changedAt >= moved, outcomes.first?.ok == true, trail.last?.ends == false {
                finished = true
                trail.end("Done.", now: now)
                return
            }
            let waited = now
            if patience > 0 { await change(within: patience) }
            // Told that nothing came, it stops waiting for it.
            actedAt = moved > 0 ? moved : here != nil && patience > 0 ? waited : nil
        }
        finished = true
        tell("That took too many steps, so I stopped.")
        trail.end(answered, now: now)
    }
    // MARK: Without a model

    /// The app in front, in small letters. Empty while that isn't known.
    var front = ""
    private var calculator: Bool { front == "calculator" }
    private var browsing: Bool { ["safari", "home screen"].contains(front) }
    private enum Way { case done, left, no, part(String) }
    /// The words on the screen now.
    private func look() async -> ScreenRead? {
        guard let image = capture?.latestFrame, ScreenFrame.hasContrast(image) else { return nil }
        return await Task.detached(priority: .userInitiated) { try? await ScreenRead.of(image) }.value
    }
    /// A row that may still be sliding in.
    private func find(_ name: String, within seconds: Double) async -> ScreenRead.Item? {
        let end = now + seconds
        while active, !Task.isCancelled {
            let seen = changedAt
            if let item = await look()?.named(name) { return item }
            guard now < end else { return nil }
            if changedAt == seen { await change(within: min(0.4, end - now)) }
        }
        return nil
    }
    /// A symbol has no words on it, but its app gives it a name.
    private func known(_ name: String) async -> ScreenRead.Item? {
        guard let image = capture?.latestFrame else { return nil }
        let started = now, all = await controls?()
        note(String(format: "%d names from iOS in %.2fs%@", all?.items?.count ?? 0, now - started, all?.whole == true ? "" : all?.reason.map { ", \($0)" } ?? ", not all"))
        guard let all, all.upright == (image.height >= image.width), let item = all.named(name) else { return nil }
        return .init(text: item.label, box: CGRect(x: item.x, y: item.y, width: 0, height: 0))
    }
    private func touch(_ spot: CGPoint) async -> Bool {
        let sent = now
        guard await deliver([.tap(spot.x, spot.y)]) else { return false }
        await settle(since: sent, least: 0.12, most: 1.8, slow: 1.3)
        return changedAt >= sent
    }
    /// `patient` waits for a page that only just opened.
    private func go(_ way: Direct, patient: Bool = false) async -> Way {
        let started = now
        answered = ""
        counters["direct", default: 0] += 1
        // The text is read by another part of iOS. The model may only slow it down.
        if case .tap = way {} else { glanced = nil; here?.look(nil) }
        func over(_ how: String, _ way: Way) -> Way {
            note(String(format: "directly: %@, %.2fs after the voice, took %.2fs", how, started - quietAt, now - started))
            if case .done = way { onStep?(.success) }
            return way
        }
        switch way {
        case .tap(let name): show(.tap, "“\(name)”")
        case .keys(let keys): show(.type, keys)
        case .sum: show(.type)
        case .page(let name, _): show(.open, "Settings, \(name)")
        case .set(let setting, _): show(.open, "Settings, \(setting.name)")
        }
        switch way {
        case .tap(let name):
            var item = await find(name, within: 0), how = "tapped"
            if item == nil, let known = await known(name) { item = known; how = "by its name in iOS, tapped" }
            if item == nil, patient { item = await find(name, within: 1.5) }
            guard let item else { return over("nothing or more than one thing is named “\(name)”", .no) }
            if MindStep.costs(item.text), !(await consent("Tap “\(item.text)”?")) { tell("OK, I left it."); return over("not allowed", .left) }
            await hush()
            guard !Task.isCancelled else { return .no }
            glanced = nil
            here?.look(nil)
            return await touch(item.on == nil ? item.spot : item.knob) ? over("\(how) “\(item.text)”", .done) : over("“\(item.text)” did nothing", .no)
        case .keys(let keys):
            return await type(keys) ? over("keys \(keys)", .done) : over("no keys found", .no)
        case .sum(let sum):
            if sum.shown, !calculator { let sent = now; if await deliver([.open("Calculator")]) { await settle(since: sent, least: 0.3, most: 2.2) } }
            if sum.shown || calculator { _ = await type("CC" + sum.keys + "=") }
            tell(sum.told)
            return over("sum \(sum.keys)", .done)
        case .page(let name, let address):
            return await deliver([.page(address)]) ? over("Settings, \(name)", .done) : over("Settings didn't open", .no)
        case .set(let setting, let on):
            let sent = now
            guard await deliver([.page(setting.address)]) else { return over("Settings didn't open", .no) }
            await settle(since: sent, least: 0.3, most: 1.6)
            let place = Way.part("Settings, \(setting.name)")
            for row in setting.way {
                guard let item = await find(row, within: 2.5), await touch(item.spot) else { return over("no \(row)", place) }
            }
            if let other = setting.other {
                guard let item = await find(on ? setting.row : other, within: 2.5) else { return over("no \(setting.row)", place) }
                _ = await touch(item.spot)
                tell("\(setting.name) is \(on ? "on" : "off").")
                return over("\(setting.name) \(on)", .done)
            }
            guard let item = await find(setting.row, within: 2.5), let was = item.on else { return over("no switch for \(setting.row)", place) }
            if was == on { tell("\(setting.name) is already \(on ? "on" : "off")."); return over("already so", .done) }
            _ = await touch(item.knob)
            for _ in 0..<4 {
                if await look()?.named(setting.row)?.on == on { tell("\(setting.name) is \(on ? "on" : "off")."); return over("\(setting.name) \(on)", .done) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return over("the switch didn't move", place)
        }
    }
    private func type(_ keys: String) async -> Bool {
        guard let pad = await look()?.keypad() else { return false }
        let spots = keys.map(pad)
        guard !spots.contains(nil) else { return false }
        for spot in spots.compactMap({ $0 }) {
            guard !Task.isCancelled, await deliver([.tap(spot.x, spot.y)]) else { return false }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return true
    }

    /// Old requests go first, and a result never without its step.
    private func trim() {
        var rest = Array(history.suffix(90))
        while let first = rest.first, first["role"] as? String != "user" { rest.removeFirst() }
        history = rest
    }
    private func tell(_ words: String) {
        answered = words
        said = words
        if here != nil { note("said “\(words)”") }
        line.said(words, question: words.hasSuffix("?"))
        if SpeechChoice.aloud {
            let said = Self.words(words)
            spoken.append((Set(said), now + 5 + 0.5 * Double(said.count)))
        }
        onAnswer?(String(words.prefix(2048)))
    }

    private var answered = ""
    /// Said once in a call.
    private var repairTold = false

    private func carryOut(_ step: Step, words: String, first: Bool, moved: inout Double, needsPicture: inout Bool, patience: inout Double, over: inout Bool) async -> Outcome {
        let known = ["tap", "press_and_hold", "scroll", "type_text", "open_app", "press", "drag", "wait", "reply", "confirm", "hang_up", "ignore"].contains(step.name)
        counters[known ? step.name : "other", default: 0] += 1
        func outcome(_ ok: Bool, _ note: String = "") -> Outcome { Outcome(step: step, ok: ok, note: note) }
        if let kind = CallStage.Kind(step: step.name) { show(kind, choice?.say) }
        switch PhoneMove.read(step.name, step.arguments.isEmpty ? "{}" : step.arguments, size: hands.pixels ? shown?.size ?? (1000, 1000) : (1000, 1000)) {
        case .refused(let why): return outcome(false, why)
        case .ignore: over = true; ignored = true; return outcome(true)
        case .reply(let text):
            tell(text)
            over = true
            return outcome(true, "The owner got it.")
        case .confirm(let question):
            needsPicture = true
            return outcome(true, await consent(question) ? "The owner allows it." : "The owner says no. Don't do it.")
        case .hangUp(let quoted):
            if PhoneMove.farewell(quoted, heard: words), line.mayHangUp() { over = true; onHangup?(); return outcome(true) }
            return outcome(false, "The owner didn't ask to end the call.")
        case .look(let seconds): patience = seconds; return outcome(true)
        case .tap(let x, let y):
            #if DEBUG
            note("tap \(step.arguments)")
            #endif
            if let why = outdated(x, y, first: first) { counters["moved", default: 0] += 1; return outcome(false, why) }
            moved = now
            return await deliver([.tap(x, y)]) ? outcome(true) : outcome(false, "The tap didn't arrive.")
        case .hold(let x, let y, let seconds):
            if let why = outdated(x, y, first: first) { counters["moved", default: 0] += 1; return outcome(false, why) }
            moved = now
            needsPicture = true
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
            if case let .drag(x, y, _, _, _)? = gestures.first, let why = outdated(x, y, first: first) {
                return outcome(false, why)
            }
            // The model must inspect the result of a scroll, selection,
            // edit or app switch before using another tool.
            needsPicture = true
            let ok = await deliver(gestures) { at = $0 }
            moved = at
            if !ok, gestures.contains(where: \.types) {
                return outcome(false, "Input may have arrived in part. Check the field before correcting it. Never repeat an uncertain submission.")
            }
            return ok ? outcome(true) : outcome(false, step.name == "open_app" ? (here == nil ? "No app opened under that name. Try search." : "This iPhone has no app with that name.") : "It didn't arrive.")
        }
    }

    private func deliver(_ gestures: [Gesture], each: (Double) -> Void = { _ in }) async -> Bool {
        let expected = view
        for gesture in gestures {
            // A repair invalidates the picture that prompted this gesture.
            if !gesture.navigation {
                let limit = now + 6
                while alive, clear?() == false, now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
                guard expected == view, clear?() != false else { return false }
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
        let request = OwnerAsk(["text": question]), before = stage.kind
        asked = (request.id, nil)
        show(.asking, request.text)
        defer { asked = nil; onAsked?(request); if active, !Task.isCancelled { show(before) } }
        guard await onAsk?(request) == true else { return false }
        let end = now + 90
        while asked?.yes == nil, now < end, active, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
        return asked?.yes == true && active
    }

    // MARK: Screen

    private func follow() async {
        guard let (image, at) = capture?.snapshot, at != seenAt else { return }
        let before = seen
        seenAt = at
        let next = await Task.detached(priority: .userInitiated) { ScreenPatch.outline(image) }.value
        guard !next.isEmpty else { return }
        // The screen arrives, even while nobody asks for anything.
        onFrame?()
        // iOS draws a pulsing dot while the screen is shared, so a new frame alone says nothing.
        if ScreenPatch.differs(before, next) { changedAt = at; seen = next }
    }
    /// `slow`: how long nothing may happen before that counts as an answer.
    private func settle(since: Double, least: Double, most: Double, rest: Double = 0.12, slow: Double = 0.25) async {
        while active, !Task.isCancelled {
            let spent = now - since
            if spent >= most * slack { return }
            // A frame from before the step says nothing about after it.
            let still = now - changedAt >= rest && seenAt > since
            // Nothing moved at all: it may only be slow to start.
            if spent >= least, still, changedAt >= since || spent >= least + slow { return }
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
        if here != nil {
            let early = step == nil && glanced?.changed == changedAt ? glanced?.image : nil
            if early != nil { counters["glanced", default: 0] += 1 }
            glanced = nil
            shown = (early ?? image, view, (1000, 1000))
            counters["pictures", default: 0] += 1
            if let step, changedAt < step { trail.stood() }
            return [:]
        }
        guard let photo = await Task.detached(priority: .userInitiated, operation: { ScreenPatch.photo(image, tall: side) }).value else { return nil }
        shown = (image, view, (Double(photo.width), Double(photo.height)))
        counters["pictures", default: 0] += 1
        return ["role": "user", "content": [
            ["type": "text", "text": (hands.pixels ? "The screen now, \(photo.width) by \(photo.height) pixels" : "The screen now")
                + (step.map { changedAt < $0 } == true ? ". Nothing on it changed since your last step, so it may still be loading:" : ":")],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + photo.data.base64EncodedString()]],
        ] as [[String: Any]]]
    }

    // MARK: Model

    private struct Piece { struct Call { let index: Int; let id: String?; let name: String?; let arguments: String? }; var text: String?; var calls = [Call]() }

    private(set) var spent = 0.0

    /// The screen changed after the picture, before the first step was chosen.
    private struct Moved: Error {}

    /// With `watch`, a screen that moves on ends this with `Moved`, so a new
    /// picture can go out at once instead of an answer to an old one.
    private func ask(_ messages: [[String: Any]], watch: Bool) throws -> AsyncThrowingStream<Piece, Error> {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Mobile Dive", forHTTPHeaderField: "X-Title")
        request.networkServiceType = .responsiveData
        request.httpBody = try JSONSerialization.data(withJSONObject: setup.body(messages, hands: hands, folds: capture?.pose?.folds == true))
        let looked = seen, started = now, sent = request
        return AsyncThrowingStream { feed in
            var chosen = false
            let reader = Task { @MainActor [weak self] in
                do {
                    guard let (bytes, response) = try await self?.first(sent) else { feed.finish(); return }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        #if DEBUG
                        var reply = Data()
                        for try await byte in bytes { reply.append(byte); if reply.count > 600 { break } }
                        self?.note("HTTP \(status) " + String(decoding: reply, as: UTF8.self))
                        #endif
                        throw Refusal(status: status)
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: "), line != "data: [DONE]",
                              let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8))) as? [String: Any] else { continue }
                        if let error = event["error"] as? [String: Any] { throw Refusal(status: error["code"] as? Int ?? 500) }
                        if let cost = (event["usage"] as? [String: Any])?["cost"] as? Double { self?.spent += cost }
                        let delta = ((event["choices"] as? [[String: Any]])?.first?["delta"]) as? [String: Any]
                        var piece = Piece(text: delta?["content"] as? String)
                        piece.calls = (delta?["tool_calls"] as? [[String: Any]] ?? []).map {
                            let function = $0["function"] as? [String: Any]
                            return .init(index: $0["index"] as? Int ?? 0, id: $0["id"] as? String, name: function?["name"] as? String, arguments: function?["arguments"] as? String)
                        }
                        if !piece.calls.isEmpty || piece.text?.isEmpty == false { chosen = true }
                        feed.yield(piece)
                    }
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
    /// What the model on this phone chose last.
    private var choice: MindStep?
    private var logged = ""
    /// The same on this phone. One step at a time: it costs seconds, and the
    /// next one needs the new screen anyway. It thinks first only when a quick
    /// answer looks wrong, because that takes three times as long.
    private func askHere(watch: Bool) -> AsyncThrowingStream<Piece, Error> {
        let looked = seen, started = now
        choice = nil
        return AsyncThrowingStream { feed in
            // A page that loads after the picture was taken makes the answer worthless.
            let guardian = Task { @MainActor [weak self] in
                while watch, !Task.isCancelled, let self, choice == nil {
                    if changedAt > started - 0.05, now - changedAt >= 0.25, ScreenPatch.differs(looked, seen), !Task.isCancelled {
                        note("the screen changed meanwhile, looking again")
                        feed.finish(throwing: Moved())
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
            let reader = Task { @MainActor [weak self] in
                do {
                    guard let self, let here, let shown else { feed.finish(); return }
                    let number = trail.count + 1
                    @MainActor func read(_ thinking: Bool) async throws -> MindStep? {
                        let awake = here.awake, asked = self.now
                        self.think(slowly: thinking)
                        let answer = try await here.ask(shown.image, self.trail.words, thinking: thinking)
                        if awake { self.spans[thinking]?.append(self.now - asked) }
                        self.note("model \(number): \(answer.note) · \(MindLog.vitals())\n\(MindLog.brief(answer.text))")
                        return MindStep(answer.text)
                    }
                    // The steps so far are in the log already.
                    if logged != trail.request { logged = trail.request; note("asking \(number): \(trail.words)") } else if watch { note("asking \(number)\(trail.stands ? ", nothing changed" : "")") }
                    let byName = here.thinks ? nil : try await named(here, shown.image, number)
                    var step = byName
                    if step == nil { step = try await read(here.thinks) }
                    if byName == nil, !here.thinks, let why = trail.doubts(step), !(step?.kind == "status" && nearly) {
                        counters["thought", default: 0] += 1
                        note("thinking again: \(why)")
                        step = try await read(true) ?? step
                    }
                    await hush()
                    if let again = step, trail.typed(again), let words = again.types, await look()?.shows(words) == true {
                        step = .alreadyVisible
                    }
                    guard let step else { throw MindMuddle() }
                    choice = step
                    var move = step.move
                    if !trail.allowed, let question = step.question(for: trail.request) ?? (byName.map { $0.kind == "click" && MindStep.costs($0.say) } == true ? step.say : nil) {
                        note("asking the owner: \(question)")
                        if await consent(question) { trail.allowed = true } else { move = ("reply", ["text": "OK, I left it."]) }
                    }
                    try Task.checkCancellation()
                    let arguments = String(decoding: try JSONSerialization.data(withJSONObject: move.arguments, options: [.sortedKeys]), as: UTF8.self)
                    feed.yield(Piece(calls: [.init(index: 0, id: "step", name: move.name, arguments: arguments)]))
                    feed.finish()
                } catch { feed.finish(throwing: error) }
            }
            feed.onTermination = { _ in reader.cancel(); guardian.cancel() }
        }
    }
    /// A step picked from the names that iOS gives, in half a second. Reading
    /// the picture takes three, so that is only for what this isn't sure of.
    private func named(_ here: PhoneMind, _ picture: CGImage, _ number: Int) async throws -> MindStep? {
        nearly = false
        guard english, here.awake, !trail.asks, !trail.stands, let controls else { return nil }
        let started = now
        // A long web page. The picture will be needed, and half of a step is reading it.
        let late = Task { try await Task.sleep(for: .milliseconds(600)); here.look(picture) }
        defer { late.cancel() }
        guard let all = await controls() else { return nil }
        late.cancel()
        let read = now - started
        try Task.checkCancellation()
        guard all.whole == true, all.upright == (picture.height >= picture.width), let list = MindList(all, for: trail.request) else {
            note(String(format: "names \(number): no use, %d in %.2fs%@", all.items?.count ?? 0, read, all.reason.map { ", \($0)" } ?? (all.whole == true ? "" : ", not all")))
            return nil
        }
        // The switch it touched is where its owner wants it.
        if let want = trail.wants, let flipped, let item = all.items?.first(where: { $0.label == flipped }), item.on == want {
            note(String(format: "names \(number): “%@” is %@ now, read in %.2fs", flipped, want ? "on" : "off", read))
            return .told("“\(flipped)” is \(want ? "on" : "off").")
        }
        do {
            let one = try await here.choose(list, trail.words)
            nearly = trail.count > 0 && one.done >= MindList.nearly
            if trail.count > 0, one.done >= MindList.done {
                note(String(format: "names \(number): \(one.note.replacingOccurrences(of: "%", with: "%%")) · all %.2fs · so it is done", now - started))
                return .told("Done.")
            }
            var notes = one.note, sure = false
            if let pick = one.pick, !pick.row.twin, pick.row.item.back == true ? trail.back : one.taps > MindList.taps {
                // Named by its owner and picked by the AI.
                sure = pick.sure >= (trail.named(pick.row.item.label) ? MindList.maybe : MindList.sure)
                if !sure, pick.sure >= MindList.maybe {
                    let two = try await here.choose(list, trail.words, again: true)
                    notes += " · " + two.note
                    sure = two.taps > MindList.taps && MindList.agree(pick, two.pick)
                }
            }
            var step: MindStep?
            if sure, let item = one.pick?.row.item {
                step = .tap(item)
                if let on = item.on, on == trail.wants {
                    step = .told("“\(item.label)” is already \(on ? "on" : "off").")
                } else if item.on != nil, trail.wants == nil {
                    notes += " · nobody said on or off"
                    step = nil
                } else if let why = trail.doubts(step) {
                    notes += " · \(why)"
                    step = nil
                } else if await !ScreenRead.fits(item, on: picture) {
                    notes += " · other words are there"
                    step = nil
                } else { flipped = item.on == nil ? nil : item.label }
            }
            counters[step == nil ? "by-picture" : "by-name", default: 0] += 1
            note(String(format: "names \(number): %@ · read in %.2fs, all %.2fs · %@", notes, read, now - started, step.map { "so: \($0.say)" } ?? "so the picture"))
            return step
        } catch {
            try Task.checkCancellation()
            note("names \(number) failed: \(error)")
            return nil
        }
    }
    /// The names say that it may be done.
    private var nearly = false
    /// The switch that was touched last.
    private var flipped: String?
    private struct MindMuddle: LocalizedError { var errorDescription: String? { "The AI on this iPhone gave no clear step." } }
    /// Now and then a request sits in a queue for eight seconds. A second one
    /// is sent after a while, and whichever answers first counts.
    private func first(_ request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let http = http
        #if DEBUG
        let meter = Meter { [weak self] note in Task { @MainActor in self?.note(note) } }
        #else
        let meter: Meter? = nil
        #endif
        return try await withThrowingTaskGroup(of: (URLSession.AsyncBytes, URLResponse).self) { group in
            group.addTask { try await http.bytes(for: request, delegate: meter) }
            group.addTask {
                try await Task.sleep(for: .seconds(2.2))
                return try await http.bytes(for: request, delegate: meter)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    struct Refusal: Error {
        let status: Int
        var fault: FlightFault {
            switch status {
            case 400: .service("The model turned down its settings. Look under Your AI, Advanced.", by: "OpenRouter")
            case 401: .account("OpenRouter didn’t accept the saved key. Connect it again.", at: "OpenRouter")
            case 404: .service("No service on OpenRouter runs this model with these settings.", by: "OpenRouter")
            case 402: .service("Your OpenRouter credit has run out.", by: "OpenRouter")
            case 403: .service("This OpenRouter key isn’t allowed to use the model.", by: "OpenRouter")
            default: FlightFault.service("OpenRouter couldn’t do that step.", by: "OpenRouter").traced("HTTP \(status)")
            }
        }
    }
    /// Opens the connection before the first request needs it.
    private func warm() {
        guard here == nil else { return }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!, timeoutInterval: 8)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let http = http
        Task.detached { _ = try? await http.data(for: request) }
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
        guard !Task.isCancelled else { return false }
        if let state { return state }
        // A replacement request waits for its predecessor. Cancellation must
        // release a speculative turn even if no final transcript ever comes.
        let allowed = await withTaskCancellationHandler {
            await withCheckedContinuation { waiting.append($0) }
        } onCancel: {
            Task { @MainActor in self.shut() }
        }
        return allowed && !Task.isCancelled
    }
}

/// Streaming speech recognition: words while the owner talks, and a sentence
/// about half a second after they stop.
final class RouterEars: @unchecked Sendable {
    struct Words: Sendable { let text: String; let final: Bool; let finished: Double }
    private static let settings = "&audio_format=pcm_16000&commit_strategy=vad&vad_silence_threshold_secs=0.45&min_silence_duration_ms=100&filter_background_audio=true"
    private let socket: URLSessionWebSocketTask
    private let session = URLSession(configuration: .ephemeral)
    private(set) var mayRetry = true

    init(key: String, model: RouterSetup.Ears) {
        var request = URLRequest(url: URL(string: "wss://openrouter.ai/api/alpha/realtime?model=" + model.rawValue + Self.settings)!, timeoutInterval: 20)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("Mobile Dive", forHTTPHeaderField: "X-Title")
        socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 1 << 20
    }
    func open() async throws {
        socket.resume()
        while true {
            let event = try await receive()
            if event["message_type"] as? String == "session_started" { return }
            if (event["message_type"] as? String ?? "").contains("error") { throw FlightFault.service("OpenRouter turned down speech recognition.", by: "OpenRouter") }
        }
    }
    func send(_ sound: Data) {
        socket.send(.string("{\"message_type\":\"input_audio_chunk\",\"commit\":false,\"sample_rate\":16000,\"audio_base_64\":\"" + sound.base64EncodedString() + "\"}")) { _ in }
    }
    /// Nil when the line was closed on purpose.
    func next() async throws -> Words? {
        while true {
            let event = try await receive()
            let text = event["text"] as? String ?? ""
            switch event["message_type"] as? String {
            case "partial_transcript": return Words(text: text, final: false, finished: event["turn_probability"] as? Double ?? 0)
            case "committed_transcript", "committed_transcript_with_timestamps": return Words(text: text, final: true, finished: 1)
            case "session_time_limit_exceeded": throw URLError(.networkConnectionLost)
            default: continue
            }
        }
    }
    private func receive() async throws -> [String: Any] {
        do {
            while true {
                try Task.checkCancellation()
                let data: Data
                switch try await socket.receive() {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: continue
                }
                if let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return event }
            }
        } catch {
            if error is CancellationError { throw error }
            switch (socket.response as? HTTPURLResponse)?.statusCode {
            case 401: mayRetry = false; throw GlideError.account("OpenRouter didn’t accept the saved key. Connect it again.")
            case 402: mayRetry = false; throw FlightFault.service("Your OpenRouter credit is too low. A call needs about $1 to start.", by: "OpenRouter")
            case 403: mayRetry = false; throw FlightFault.service("This OpenRouter key isn’t allowed to use live speech.", by: "OpenRouter")
            case 429: throw FlightFault.service("OpenRouter is busy. Wait a minute and try again.", by: "OpenRouter")
            default: throw error
            }
        }
    }
    func close() {
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}
