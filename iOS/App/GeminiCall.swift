import CoreGraphics
import Foundation

/// A call to Gemini Live. It listens and talks by itself, but has no computer
/// control of its own, so it gets the steps of `PhoneMove`. Each result carries
/// the picture of the finished screen, so the next step can't be planned
/// without it. In between, Gemini takes one picture a second at most, sent only
/// when the screen changed.
@MainActor final class GeminiCall: PhoneCall {
    typealias Call = GeminiWire.Call
    private let microphone = LiveVoice(rate: 16_000)
    private let dial: () -> (any GeminiSocket)?
    private let models: [String]
    private var socket: (any GeminiSocket)?
    private weak var capture: PhoneCapture?
    private var active = false
    private var tasks = [Task<Void, Never>]()

    var voice: any VoiceInput { microphone }
    private(set) var counters = [String: Int]()
    private(set) var errors = 0
    private(set) var mayRejoin = true
    private(set) var busyAt = 0.0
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
    var alive: Bool { active && valid?() == true }

    // MARK: What Gemini has seen
    static let spacing = 1.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var changedAt = 0.0, seenAt = 0.0, seen = [UInt8]()
    private var shown: (image: CGImage, outline: [UInt8])?
    private var sentAt = 0.0, sentCaptured = 0.0
    private var view: UInt64 = 0, sentView: UInt64 = 0
    private var viewSince = 0.0, viewAt = 0.0
    private var busy = false

    // MARK: Steps
    /// The picture a step was planned on. A newer one may be out by its turn.
    private struct Seen { let image: CGImage?, current: Bool, at: Double, arrival: Double }
    private typealias Planned = (call: Call, seen: Seen)
    private var waiting = [Planned]()
    private var gatherUntil = 0.0, fencedAt = 0.0, droppedAt = 0.0
    private var cancelled = Set<String>()
    private var line = CallLine()
    private var spoken = "", heard = "", heardOut = false
    private var asked: (id: UUID, yes: Bool?)?
    private var excused = false
    /// When a result left that Gemini hasn't reacted to yet.
    private var unanswered: Double?
    /// Steps chosen before a swipe no longer fit the page.
    private var movedAt = 0.0
    /// A step that comes twice gets its first result back.
    private var receipts = [String: [String: Any]]()

    init(models: [String] = GeminiWire.models,
         dial: @escaping () -> (any GeminiSocket)? = { GeminiVault.read().flatMap(GeminiWire.address).map(GeminiWebSocket.init) }) {
        self.models = models; self.dial = dial
    }

    // MARK: Line
    func connect(account: GlideAccount, capture: PhoneCapture, earlier: String?) async throws {
        self.capture = capture
        let before = earlier.map {
            "\nThe connection dropped and is back. The user is still here. Don't greet them again." +
                ($0.isEmpty ? "" : " The last thing you told them was: \"\($0.prefix(600))\".")
        } ?? ""
        let line = try await open(PhoneMove.manual(pixels: false, folds: capture.pose?.folds == true, live: true) + before)
        active = true
        try await onConnected?()
        try Task.checkCancellation()
        let (pieces, sink) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(40))
        microphone.send = { sink.yield($0) }
        tasks = [
            Task { [weak self] in
                for await piece in pieces { try? await self?.post(GeminiWire.sound(piece)) }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                    await self?.watch()
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
                    await self?.runWaiting()
                }
            }
        ]
        while active {
            let data: Data
            do { data = try await line.receive() } catch { throw lost(error, line) }
            try Task.checkCancellation()
            for event in GeminiWire.events(data) {
                switch event {
                case .ready: break
                case .words(let text): unanswered = nil; said(text)
                case .heard(let text):
                    unanswered = nil
                    if heardOut { heard = ""; heardOut = false }
                    heard += text
                case .turnOver: spoken = ""; heardOut = true
                case .calls(let batch):
                    unanswered = nil
                    let seen = Seen(image: shown?.image, current: sentView == view, at: sentAt, arrival: now)
                    if waiting.isEmpty { gatherUntil = now + 0.015 }
                    waiting += batch.map { ($0, seen) }
                case .cancel(let ids): cancelled.formUnion(ids)
                case .leaving: onTrouble?("gemini leaving")
                }
            }
        }
    }
    /// One model runs the call. The next is only tried when the quota of the
    /// one before it is used up.
    private func open(_ instructions: String) async throws -> any GeminiSocket {
        for (index, model) in models.enumerated() {
            guard let line = dial() else { break }
            socket = line
            do {
                try await post(GeminiWire.setup(instructions, model: model))
                try await opened(line)
                return line
            } catch {
                guard line.ending.kind == .quota, index + 1 < models.count, !Task.isCancelled else { throw lost(error, line) }
                onTrouble?("gemini quota, next model")
                line.close()
            }
        }
        mayRejoin = false
        throw GeminiEnding(reason: "API key").fault
    }
    /// Nothing may be sent before Gemini accepts the setup.
    private func opened(_ line: any GeminiSocket) async throws {
        let limit = Task { try await Task.sleep(for: .seconds(20)); line.close() }
        defer { limit.cancel() }
        while true {
            let events = GeminiWire.events(try await line.receive())
            try Task.checkCancellation()
            if events.contains(where: { if case .ready = $0 { return true } else { return false } }) { return }
        }
    }
    private func lost(_ error: Error, _ line: any GeminiSocket) -> Error {
        if Task.isCancelled || error is CancellationError { return CancellationError() }
        let ending = line.ending
        errors += 1
        if ending.kind != .other { mayRejoin = false }
        onTrouble?(ending.note)
        return ending.fault
    }
    private func post(_ message: [String: Any]) async throws {
        guard let socket else { throw CancellationError() }
        try await socket.send(String(decoding: JSONSerialization.data(withJSONObject: message), as: UTF8.self))
    }
    func close() {
        active = false
        microphone.stop()
        tasks.forEach { $0.cancel() }
        tasks = []
        socket?.close()
        socket = nil
    }

    // MARK: From FlightLive
    func arm() { if active { microphone.enabled = true } }
    func say(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !words.isEmpty, words.utf8.count <= 4000 else { return false }
        line.moved()
        heard = words; heardOut = true
        Task { try? await post(GeminiWire.text(words)) }
        return true
    }
    private func said(_ text: String) {
        spoken += text
        let words = String(spoken.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2048))
        guard !words.isEmpty else { return }
        busyAt = now
        line.said(words, question: words.hasSuffix("?") || words.hasSuffix("？"))
        onAnswer?(words)
    }
    func changeView(_ revision: UInt64, after time: Double) {
        guard revision > view else { return }
        view = revision; viewSince = time; viewAt = now
        fencedAt = sentCaptured > time ? sentAt : now
        // The picture of the new app may already have been sent.
        if sentCaptured > time { sentView = revision }
    }
    func fence() { sentView = 0; viewAt = now; fencedAt = now }

    // MARK: Screen
    /// Look at the newest frame. False when there is none worth showing.
    @discardableResult private func look() -> Bool {
        guard let capture, capture.lastFrameAt > 0, let frame = capture.latestFrame else { return false }
        if seenAt == capture.lastFrameAt { return true }
        let next = ScreenPatch.outline(frame)
        guard ScreenFrame.hasContrast(frame), !next.isEmpty else { return false }
        seenAt = capture.lastFrameAt
        if ScreenPatch.differs(seen, next) { changedAt = now; seen = next }
        return true
    }
    private func still(for quiet: Double) -> Bool { now - changedAt >= quiet }
    /// Beside the steps: show what changes by itself, once it rests.
    private func watch() async {
        // Now and then it falls silent halfway. One word gets it going.
        if let since = unanswered, now - since > 3 {
            unanswered = nil
            counters["nudge", default: 0] += 1
            try? await post(GeminiWire.text("Go on."))
        }
        guard alive, !busy, look(), now - sentAt >= Self.spacing else { return }
        let changed = shown.map { ScreenPatch.differs($0.outline, seen) } ?? true
        let stale = sentAt < fencedAt || sentView != view && now - viewAt >= 0.3
        guard changed || stale || now - sentAt > 10 else { return }
        guard still(for: 0.15) || now - sentAt > Self.spacing + 0.8 else { return }
        busy = true
        defer { busy = false }
        await show()
    }
    private func show() async {
        let wait = sentAt + Self.spacing - now
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        await send { GeminiWire.picture($0) }
    }
    /// Send the newest frame in a message.
    @discardableResult private func send(in message: (Data) -> [String: Any]) async -> Bool {
        guard alive, look(), let frame = capture?.latestFrame else { return false }
        let version = view, captured = seenAt, outline = seen
        let photo = await Task.detached(priority: .userInitiated) { ScreenPatch.photo(frame, tall: 1536) }.value
        guard alive, let photo, (try? await post(message(photo.data))) != nil else { return false }
        shown = (frame, outline); sentCaptured = captured; sentAt = now
        // A frame from before the switch counts once nothing more came.
        if version == view, captured > viewSince || now - viewAt >= 0.3 { sentView = version }
        counters["pictures", default: 0] += 1
        onFrame?()
        return true
    }
    /// Until the screen has finished reacting, and no longer than `limit`.
    private func settle(since start: Double, limit: Double) async {
        while active, now - start < limit {
            look()
            // Something moved and came to rest, or nothing moved at all.
            if still(for: 0.1), changedAt > start || now - start >= 0.2 { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Running steps
    private struct Refused: Error { let words: String }
    /// Gemini sends steps it planned together as separate messages. They run
    /// as one batch, and cost one picture.
    private func runWaiting() async {
        guard !waiting.isEmpty, now >= gatherUntil, !busy, active else { return }
        let batch = waiting
        waiting = []
        await run(batch)
    }
    private func run(_ batch: [Planned]) async {
        busy = true
        defer { busy = false }
        var results = [(call: Call, response: [String: Any])]()
        // Words may be looked for on the screens this batch itself opens, no others.
        var expected = view
        // What the screen looked like when a finger last came down, and where.
        var touched: Touch?
        // Typing changes the screen too, so what follows it allows for more.
        var acted = false
        let began = now
        var start = now, limit = 0.0, failed = false, ignored = false
        for (call, planned) in batch {
            var seen = planned
            // Also for a step that was skipped: it must not run when it comes again.
            defer { receipts[call.id] = results.last?.response }
            if let earlier = receipts[call.id] { results.append((call, earlier)); continue }
            // Later steps were planned on the ones before them.
            if failed { results.append((call, ["error": "Not done yet. Look at the new screen first."])); continue }
            var done = 0, note = "ok"
            do {
                var move = PhoneMove.read(call.name, call.arguments)
                let next = call.args["next"] as? [String] ?? []
                guard next.count <= 8, next.allSatisfy(GeminiFinder.usable) else { throw Refused(words: "next takes up to 8 names of at least two letters. Nothing was done.") }
                guard !cancelled.contains(call.id) else { throw Refused(words: "Stopped by the owner.") }
                switch move {
                case .refused(let why): throw Refused(words: why)
                case .ignore: ignored = true
                case .reply(let words): onAnswer?(words)
                case .hangUp(let quoted):
                    guard await farewell(quoted), line.mayHangUp() else { throw Refused(words: "The owner didn't ask to end the call.") }
                    guard !cancelled.contains(call.id) else { throw Refused(words: "Stopped by the owner.") }
                    onHangup?()
                    return
                case .confirm(let question):
                    try check(call, seen, scrolls: true)
                    guard await consent(question, call.id) else { throw Refused(words: "The owner says no. Don't do it.") }
                    note = "The owner allows it."
                    // Answering may have opened Mobile Dive. Give the app time to return.
                    let end = now + 2.5
                    while !alive, active, now < end { try? await Task.sleep(for: .milliseconds(40)) }
                    start = now; limit = max(limit, 0.8)
                case .look(let seconds):
                    let from = now
                    while active, !cancelled.contains(call.id), now - from < seconds, changedAt <= from { look(); try? await Task.sleep(for: .milliseconds(30)) }
                    start = from; limit = max(limit, seconds + 1)
                case .tap, .taps, .gestures:
                    if case .tap(let x, let y) = move, let words = call.args["target"] as? String, GeminiFinder.usable(words) {
                        let place = await correct(CGPoint(x: x, y: y), words)
                        move = .tap(place.x, place.y)
                    }
                    // What each tap of this step is on.
                    var names = ([call.args] + (call.args["then"] as? [[String: Any]] ?? [])).map { $0["target"] as? String ?? "" }
                    for index in 0...next.count {
                        done = index
                        if index > 0 {
                            let place = try await find(next[index - 1], call.id, expected, after: touched, since: start)
                            move = .tap(place.x, place.y)
                            names = [next[index - 1]]
                            seen = Seen(image: capture?.latestFrame, current: true, at: now, arrival: now)
                        }
                        let gestures = move.steps, leaves = gestures.contains(where: \.navigation)
                        if leaves, results.isEmpty, index == 0, seen.arrival >= droppedAt {
                            // Opening an app doesn't depend on what is on the screen.
                            seen = Seen(image: nil, current: true, at: now, arrival: seen.arrival)
                        }
                        for (turn, gesture) in gestures.enumerated() {
                            if !gesture.navigation {
                                // Nothing was sent yet, so waiting for a repair is safe.
                                let end = now + 6
                                while alive, clear?() == false, now < end { try? await Task.sleep(for: .milliseconds(60)) }
                            }
                            // The app may have changed since the one before it.
                            try check(call, seen, scrolls: call.name == "scroll")
                            if case .tap(let x, let y) = gesture, let why = outdated(x, y, on: seen.image, first: !acted) { throw Refused(words: why) }
                            if case .tap(let x, let y) = gesture { touched = Touch(outline: self.seen, point: CGPoint(x: x, y: y), words: turn < names.count ? names[turn] : "") } else if leaves { touched = nil }
                            guard gesture.valid, try await perform?(gesture) == true else {
                                throw Refused(words: call.name == "open_app" ? "No app opened under that name. Try search." : "The step may not have arrived. Check the screen before trying again.")
                            }
                            busyAt = now
                            acted = !leaves
                            if case .drag = gesture { movedAt = now }
                        }
                        start = now
                        if leaves { expected = view }
                        limit = max(limit, leaves ? 1.5 : 0.8)
                    }
                    onStep?(.success)
                }
                counters[call.name, default: 0] += 1
                line.moved()
                results.append((call, ["result": note]))
            } catch {
                guard active, !(error is CancellationError) else { return }
                failed = true
                counters["undone", default: 0] += 1
                onStep?(.failed)
                var words = (error as? Refused)?.words ?? "It didn't arrive."
                if done > 0 { words = "Only the first \(done) of these steps were done. " + words }
                results.append((call, ["error": words]))
                // Whatever else was planned on this screen is dropped too.
                fencedAt = now; droppedAt = now
            }
        }
        if limit > 0 { await settle(since: start, limit: limit) }
        guard active else { return }
        defer { batch.forEach { cancelled.remove($0.call.id) } }
        func open() -> [(call: Call, response: [String: Any])] { results.filter { !cancelled.contains($0.call.id) } }
        // Nobody waits for a result that was taken back. The screen may still have changed.
        guard !open().isEmpty else { await show(); return }
        if await send(in: { GeminiWire.results(open(), picture: $0) }) {
            // A no, a failed step or words for someone else may well end in silence.
            // A tap that was on its way meanwhile is still for the page before the swipe.
            if movedAt >= began { movedAt = now }
            if failed { droppedAt = now } else if !ignored { unanswered = now }
            return
        }
        guard active else { return }
        try? await post(GeminiWire.results(open().map { ($0.call, $0.response.merging(["note": "The screen can't be shown right now. Wait for the next picture."]) { $1 }) }))
    }
    private struct Touch { let outline: [UInt8], point: CGPoint, words: String }
    /// The middle of the words when the place is on or right beside them. A
    /// switch at the other end of the row stays where it is.
    private func correct(_ point: CGPoint, _ words: String) async -> CGPoint {
        guard let frame = capture?.latestFrame else { return point }
        let places = await Task.detached(priority: .userInitiated) { (try? GeminiFinder.find(words, in: frame, near: point)) ?? [] }.value
            .filter { $0.insetBy(dx: -0.05, dy: -0.03).contains(point) }
        return places.count == 1 ? CGPoint(x: places[0].midX, y: places[0].midY) : point
    }
    /// Waits for the words, for the page to rest and, after a tap, for the page
    /// to react to it: the same words may be on this page and on the next.
    private func find(_ words: String, _ call: String, _ expected: UInt64, after touch: Touch?, since start: Double) async throws -> CGPoint {
        let end = now + 2.5
        var read = -1.0, again = false
        while active, now < end {
            guard !cancelled.contains(call) else { throw Refused(words: "Stopped by the owner.") }
            guard view == expected else { throw Refused(words: "Another app or page came to the front. Look at the new screen.") }
            // Without any move for this long, the page won't change by itself.
            let over = now - max(start, changedAt) > 1.2
            if alive, look(), seenAt != read, seenAt > viewSince || now - viewAt >= 0.3, still(for: 0.1),
               touch.map({ ScreenPatch.differs($0.outline, seen) }) ?? true || over, let frame = capture?.latestFrame {
                read = seenAt
                let changed = changedAt
                let places = await Task.detached(priority: .userInitiated) { (try? GeminiFinder.find(words, in: frame)) ?? [] }.value
                look()
                if changedAt == changed {
                    // The button that was just tapped, on a page that hasn't reacted yet.
                    again = touch.map { touch in
                        !ScreenPatch.differs(touch.outline, seen) &&
                            (GeminiFinder.same(touch.words, words) || places.contains { $0.insetBy(dx: -0.05, dy: -0.03).contains(touch.point) })
                    } ?? false
                    if again { continue }
                    if places.count == 1 { return CGPoint(x: places[0].midX, y: places[0].midY) }
                    if places.count > 1 { throw Refused(words: "\"\(words)\" is there \(places.count) times. Tap it by x and y.") }
                } else { read = -1 }
            } else if over, !again, read >= 0 { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        throw Refused(words: "\"\(words)\" isn't on the screen. Tap it by x and y, or scroll.")
    }
    /// Whether the screen is still the one this step was chosen on.
    private func check(_ call: Call, _ seen: Seen, scrolls: Bool) throws {
        guard !cancelled.contains(call.id) else { throw Refused(words: "Stopped by the owner.") }
        guard alive, look() else { throw Refused(words: "The phone isn't ready. Wait for the next picture.") }
        if call.name == "confirm" { return }
        guard scrolls || seen.arrival >= movedAt else { throw Refused(words: "The page moved. Look at the new screen.") }
        guard now - seen.arrival < 5 else { throw Refused(words: "That took too long. Look at the new screen.") }
        // As with Skydive: a step chosen before the app changed is dropped.
        guard seen.current, seen.at >= fencedAt else { throw Refused(words: "Another app or page came to the front. Look at the new screen.") }
    }
    /// As in `RouterCall`: a tap whose part of the screen looks different now
    /// would land on something else.
    private func outdated(_ x: Double, _ y: Double, on image: CGImage?, first: Bool) -> String? {
        guard !excused, let image, let current = capture?.latestFrame, let change = ScreenPatch.change(image, current, x: x, y: y) else { excused = false; return nil }
        // A pressed key lights up for a moment, so later taps allow for more.
        guard change > (first ? 34 : 70) else { return nil }
        // Something that keeps moving can't block the same tap twice.
        excused = true
        counters["moved", default: 0] += 1
        return "The screen changed there before the tap. Look at the new screen."
    }

    // MARK: The owner
    /// What Gemini heard may arrive a moment after the call. It can come in the
    /// other Chinese script than the words Gemini quotes.
    private func farewell(_ quoted: String) async -> Bool {
        func one(_ text: String) -> String { text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text }
        let end = now + 1
        while active {
            if PhoneMove.farewell(one(quoted), heard: one(heard)) { return true }
            guard now < end else { return false }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }
    func answer(_ id: UUID, _ yes: Bool) {
        guard asked?.id == id, asked?.yes == nil else { return }
        asked?.yes = yes
    }
    /// No answer, a step taken back and a closed call all count as no.
    private func consent(_ question: String, _ call: String) async -> Bool {
        let request = OwnerAsk(["text": question])
        asked = (request.id, nil)
        defer { asked = nil; busyAt = now; onAsked?(request) }
        guard await onAsk?(request) == true else { return false }
        let end = now + 90
        while asked?.yes == nil, now < end, active, !cancelled.contains(call), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
        return asked?.yes == true && active && !cancelled.contains(call)
    }
}
private extension PhoneMove {
    var steps: [Gesture] {
        switch self {
        case .tap(let x, let y): [.tap(x, y)]
        case .taps(let points): points.map { .tap($0.x, $0.y) }
        case .gestures(let all): all
        default: []
        }
    }
}
