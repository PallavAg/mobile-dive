import CoreGraphics
import Foundation
import Network

// The real session, wire format, socket and rules. Only the phone and Google
// are stand-ins, and the stand-in for Google listens on this Mac alone.

/// Answers like Gemini Live and keeps what it receives, with times.
final class FakeGemini: @unchecked Sendable {
    struct Entry { let at: Double; let body: [String: Any] }
    private let queue = DispatchQueue(label: "fake gemini"), lock = NSLock()
    private let listener: NWListener
    private var line: NWConnection?
    private var log = [Entry]()
    var accepts = true, reason: (Int, String)?, full = Set<String>()
    static var clock: Double { ProcessInfo.processInfo.systemUptime }

    init() throws {
        let settings = NWParameters.tcp
        settings.requiredInterfaceType = .loopback
        settings.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: settings)
        listener.newConnectionHandler = { [weak self] in self?.take($0) }
    }
    func start() async -> URL {
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: queue)
        }
        listener.stateUpdateHandler = nil
        return URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)/")!
    }
    private func take(_ next: NWConnection) { line = next; next.start(queue: queue); read(next) }
    private func read(_ from: NWConnection) {
        from.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil else { return }
            if let data, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                lock.withLock { self.log.append(Entry(at: Self.clock, body: body)) }
                if body["setup"] != nil {
                    let model = (body["setup"] as? [String: Any])?["model"] as? String ?? ""
                    if full.contains(model) { hangUp(1011, "You exceeded your current quota") } else if let reason { hangUp(reason.0, reason.1) } else if accepts { send(["setupComplete": [String: Any]()]) }
                }
            }
            read(from)
        }
    }
    func send(_ body: [String: Any]) {
        let info = NWConnection.ContentContext(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        line?.send(content: try! JSONSerialization.data(withJSONObject: body), contentContext: info, completion: .idempotent)
    }
    func hangUp(_ code: Int, _ reason: String) {
        let info = NWProtocolWebSocket.Metadata(opcode: .close)
        info.closeCode = code == 1008 ? .protocolCode(.policyViolation) : .protocolCode(.goingAway)
        line?.send(content: Data(reason.utf8), contentContext: .init(identifier: "c", metadata: [info]), completion: .idempotent)
    }
    var entries: [Entry] { lock.withLock { log } }
    func inputs(_ kind: String) -> [(at: Double, value: Any)] {
        entries.compactMap { e in (e.body["realtimeInput"] as? [String: Any])?[kind].map { (e.at, $0) } }
    }
    /// On the video stream, and inside results.
    var pictures: [Double] {
        entries.filter { e in
            if (e.body["realtimeInput"] as? [String: Any])?["video"] != nil { return true }
            let all = (e.body["toolResponse"] as? [String: Any])?["functionResponses"] as? [[String: Any]] ?? []
            return all.contains { r in
                let data = ((r["parts"] as? [[String: Any]])?.first?["inlineData"] as? [String: Any])?["data"] as? String
                return data.flatMap { Data(base64Encoded: $0) }?.starts(with: [0xff, 0xd8]) == true
            }
        }.map(\.at)
    }
    /// Ask for steps, and wait for the answer to all of them.
    func ask(_ calls: [(String, [String: Any])], wait: Double = 6) async -> (at: Double, results: [[String: Any]])? {
        let ids = calls.map { _ in UUID().uuidString }
        send(["toolCall": ["functionCalls": zip(ids, calls).map { ["id": $0, "name": $1.0, "args": $1.1] as [String: Any] }]])
        return await answer(ids, wait: wait)
    }
    func answer(_ ids: [String], wait: Double) async -> (at: Double, results: [[String: Any]])? {
        let end = Self.clock + wait
        while Self.clock < end {
            for e in entries.reversed() {
                guard let all = (e.body["toolResponse"] as? [String: Any])?["functionResponses"] as? [[String: Any]],
                      all.compactMap({ $0["id"] as? String }) == ids else { continue }
                return (e.at, all.map { $0["response"] as! [String: Any] })
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }
}

@main struct SessionChecks {
    static func eventually(_ seconds: Double = 4, _ test: @MainActor () -> Bool) async -> Bool {
        let end = FakeGemini.clock + seconds
        while FakeGemini.clock < end { if await test() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return false
    }
    static func pair() async throws -> (FakeGemini, FakePhone) {
        let google = try FakeGemini(), url = await google.start(), phone = await FakePhone(url)
        await phone.dial()
        return (google, phone)
    }
    static func live() async throws -> (FakeGemini, FakePhone) {
        let (google, phone) = try await pair()
        expect(await eventually { !google.pictures.isEmpty }, "the first picture")
        return (google, phone)
    }
    static func main() async throws {
        // Independent calls, side by side.
        async let a: Void = steps(), b: Void = changes(), c: Void = owner(), d: Void = endings(), e: Void = video()
        _ = try await (a, b, c, d, e)
        print("Passed \(Count.checks) Gemini call checks over a local WebSocket.")
    }
    static func tap(_ x: Int, _ y: Int, _ more: [String: Any] = [:]) -> (String, [String: Any]) {
        ("tap", ["target": "the control", "x": x, "y": y].merging(more) { $1 })
    }

    @MainActor static func steps() async throws {
        let (google, phone) = try await live()
        // The setup comes first and alone, and has what a long call needs.
        let setup = google.entries[0].body["setup"] as! [String: Any], config = setup["generationConfig"] as! [String: Any]
        expect(setup["model"] as? String == "models/" + GeminiWire.models[0] && config["mediaResolution"] as? String == "MEDIA_RESOLUTION_HIGH", "setup")
        expect(setup["contextWindowCompression"] != nil && setup["outputAudioTranscription"] != nil, "a call of more than two minutes")
        let words = ((setup["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        expect(words.contains("Call confirm once, right before paying") && !words.contains("call reply"), "the shared instructions, for a model that talks")
        let tools = ((setup["tools"] as! [[String: Any]])[0]["functionDeclarations"] as! [[String: Any]]).compactMap { $0["name"] as? String }
        expect(tools == PhoneMove.tools(pixels: false).compactMap { $0["name"] as? String }.filter { $0 != "reply" }, "the shared steps: \(tools)")
        let video = google.inputs("video")[0].value as! [String: Any]
        expect(video["mimeType"] as? String == "image/jpeg" && Data(base64Encoded: video["data"] as! String)!.starts(with: [0xff, 0xd8]), "a JPEG")
        await phone.hum(0.6)
        let heard = google.inputs("audio").compactMap { ($0.value as? [String: Any]) }
        expect(heard.count >= 4 && heard[0]["mimeType"] as? String == "audio/pcm;rate=16000", "the owner's voice")
        expect(Data(base64Encoded: heard[0]["data"] as! String)!.count == 1600, "50 ms at 16 kHz")
        // Open an app. The settled picture leaves before the result does.
        try await Task.sleep(for: .seconds(1))
        let before = google.pictures.count, began = FakeGemini.clock
        let opened = await google.ask([("open_app", ["name": "Calculator"])])!
        expect(opened.results[0]["result"] as? String == "ok", "\(opened.results)")
        expect(google.pictures.count == before + 1 && google.pictures.last! == opened.at, "one picture, inside the result")
        // 8 moving frames take about 0.36 s. A frame of the slide would be too early.
        expect(google.pictures.last! - began > 0.45, "not in the middle of the slide")
        print("Opening an app: settled picture and result after \(Int((opened.at - began) * 1000)) ms, of which the slide is about 360")
        // Several keys at once cost one picture, not one each.
        let keys = google.pictures.count, typed = FakeGemini.clock
        let row = await google.ask([tap(200, 620), tap(200, 740), tap(500, 620), tap(800, 740)])!
        expect(row.results.count == 4 && row.results.allSatisfy { $0["result"] as? String == "ok" }, "\(row.results)")
        expect(phone.done.suffix(4).allSatisfy { if case .tap = $0 { return true } else { return false } }, "four taps")
        expect(google.pictures.count == keys + 1, "one picture for four taps")
        print("Four taps in one go: \(Int((row.at - typed) * 1000)) ms in all")
        // Gemini sends steps it planned together as messages of their own.
        let apart = google.pictures.count, taps = phone.done.count
        for id in ["k1", "k2", "k3"] { google.send(["toolCall": ["functionCalls": [["id": id, "name": "tap", "args": tap(200, 620).1]]]]) }
        let three = await google.answer(["k1", "k2", "k3"], wait: 4)
        expect(three?.results.count == 3 && phone.done.count == taps + 3 && google.pictures.count == apart + 1, "one batch, one picture")
        // Several places in one step. Words correct a place that is a little off.
        let many = phone.done.count, places = [["x": 200, "y": 620], ["x": 500, "y": 740]]
        let all = await google.ask([tap(200, 740, ["then": places])])!
        expect(all.results[0]["result"] as? String == "ok" && phone.done.count == many + 3, "\(all.results)")
        // One step can carry the way through screens Gemini hasn't seen.
        let way = await google.ask([("open_app", ["name": "Settings", "next": ["Display & Brightness"]])])!
        guard case let .tap(wayX, wayY)? = phone.done.last else { expect(false, "found"); return }
        expect(way.results[0]["result"] as? String == "ok" && abs(wayX - 0.4) < 0.02 && abs(wayY - 0.68) < 0.01, "found at \(wayX), \(wayY)")
        _ = await google.ask([tap(420, 300, ["target": "Bluetooth"])])!
        guard case let .tap(x2, y2)? = phone.done.last else { expect(false, "corrected"); return }
        expect(abs(x2 - 0.4) < 0.02 && abs(y2 - 0.28) < 0.01, "corrected to \(x2), \(y2)")
        _ = await google.ask([tap(880, 280, ["target": "Bluetooth"])])!
        guard case let .tap(x3, _)? = phone.done.last else { expect(false, "switch"); return }
        expect(abs(x3 - 0.88) < 0.01, "a switch at the end of the row: \(x3)")
        // Slow pages with the same button. Each is tapped once, however late it comes.
        func page(_ n: Int) {
            phone.capture.latestFrame = Fixture.screen([.init(text: ["First page", "Something else here", "All done now"][n], x: 0.5, y: 0.3, size: 60), .init(text: ["Next", "Next", "Finish"][n], x: 0.5, y: 0.85)])
            phone.capture.lastFrameAt = ProcessInfo.processInfo.systemUptime
        }
        // The last one is tapped at the edge of a wide button, away from its words.
        for (wait, target, x) in [(0, "Next", 500), (60, "Next", 500), (300, "Next", 500), (800, "Next", 500), (1600, "Next", 500), (1600, "the blue continue button", 500), (1800, "Next", 850)] {
            var on = 0, hits = [Int]()
            // A page of the round before may still be on its way.
            try await Task.sleep(for: .milliseconds(1200))
            page(0)
            try await Task.sleep(for: .milliseconds(1200))
            phone.tapped = { _ in
                hits.append(on)
                guard on < 2 else { return }
                let next = on + 1
                Task { try? await Task.sleep(for: .milliseconds(wait)); on = next; page(next) }
            }
            let walk = await google.ask([tap(x, 850, ["target": target, "next": ["next", "Finish"]])], wait: 9)!
            // After 1.2 s without any move, another word is left to Gemini.
            let all = wait < 1200
            expect(hits == (all ? [0, 1, 2] : [0, 1]) && (walk.results[0]["result"] != nil) == all, "\(wait) ms: \(hits) \(walk.results)")
        }
        // The same for the last of several taps in one step.
        var late = false, turned = [Bool]()
        try await Task.sleep(for: .milliseconds(1200))
        page(0)
        try await Task.sleep(for: .milliseconds(1200))
        phone.tapped = { p in
            turned.append(late)
            guard p.y > 0.8, !late else { return }
            Task { try? await Task.sleep(for: .milliseconds(1800)); late = true; page(1) }
        }
        let both = await google.ask([tap(200, 600, ["target": "Agree", "then": [["target": "Next", "x": 850, "y": 850]], "next": ["Next"]])], wait: 9)!
        expect(turned == [false, false, true] && both.results[0]["result"] != nil, "after two taps: \(turned) \(both.results)")
        phone.tapped = nil
        _ = await google.ask([("open_app", ["name": "Settings"])])!
        let lost = phone.done.count
        let missing = await google.ask([tap(400, 200, ["next": ["Airplane Mode"]])])!
        expect((missing.results[0]["error"] as? String)?.contains("isn't on the screen") == true && phone.done.count == lost + 1, "\(missing.results)")
        _ = await google.ask([("open_app", ["name": "Calculator"])])!
        // Silence after a result gets one reminder. Words or a step don't.
        expect(await eventually(4.5) { google.inputs("text").last?.value as? String == "Go on." }, "a reminder")
        try await Task.sleep(for: .milliseconds(3500))
        expect(google.inputs("text").count == 1, "only one")
        // A step that fails stops the ones planned on it.
        let count = phone.done.count
        let chain = await google.ask([("open_app", ["name": "Nothing Here"]), tap(200, 620)])!
        expect(chain.results.allSatisfy { $0["error"] != nil } && phone.done.count == count + 1, "\(chain.results)")
        let wrong = await google.ask([("type_text", ["text": "你好"])])!
        expect((wrong.results[0]["error"] as? String)?.contains("plain Latin letters") == true, "says why it can't type that")
        // Never more than one picture a second on the video stream.
        let stream = google.inputs("video").map(\.at), gaps = zip(stream.dropFirst(), stream).map { $0 - $1 }
        expect(gaps.allSatisfy { $0 >= 0.97 }, "\(gaps)")
        // Words grow into one answer, and a new turn starts a new one.
        google.send(["serverContent": ["outputTranscription": ["text": "It is "]]])
        google.send(["serverContent": ["outputTranscription": ["text": "1,363."], "turnComplete": true]])
        google.send(["serverContent": ["outputTranscription": ["text": "Hang up?"]]])
        expect(await eventually { phone.answers == ["It is ", "It is 1,363.", "Hang up?"].map { $0.trimmingCharacters(in: .whitespaces) } }, "\(phone.answers)")
        // It can't leave right after a question, until its owner has answered.
        let bye = ("hang_up", ["owner_said": "bye"] as [String: Any])
        _ = await google.ask([bye])
        expect(phone.hungUp == 0 && phone.session.say("bye"), "not yet")
        google.send(["toolCall": ["functionCalls": [["id": "no", "name": "hang_up", "args": bye.1]]], "toolCallCancellation": ["ids": ["no"]]])
        try await Task.sleep(for: .milliseconds(1300))
        expect(phone.hungUp == 0, "taken back")
        // Words nobody said don't end it. What Gemini heard may come after the step, and in the other script.
        google.send(["serverContent": ["turnComplete": true]])
        google.send(["serverContent": ["inputTranscription": ["text": "Open Calculator"]]])
        _ = await google.ask([bye])
        expect(phone.hungUp == 0, "nobody said so")
        google.send(["serverContent": ["turnComplete": true]])
        google.send(["toolCall": ["functionCalls": [["id": "bye", "name": "hang_up", "args": ["owner_said": "掛斷電話"]]]]])
        try await Task.sleep(for: .milliseconds(200))
        google.send(["serverContent": ["inputTranscription": ["text": "挂断电话。"]]])
        expect(await eventually { phone.hungUp == 1 }, "now")
        expect(google.inputs("text").contains { $0.value as? String == "bye" }, "written words")
        phone.session.close()
        _ = await phone.call!.value
    }

    /// The screen moves on its own between the picture and the step.
    @MainActor static func changes() async throws {
        let (google, phone) = try await live()
        try await Task.sleep(for: .milliseconds(1100))
        let ran = await google.ask([tap(250, 300)])!
        expect(ran.results[0]["result"] as? String == "ok" && phone.done.count == 1, "\(ran.results)")
        phone.put("calculator")
        try await Task.sleep(for: .milliseconds(1500))
        // Another app came to the front. What was meant for the last one is dropped.
        phone.revision += 1
        phone.session.changeView(phone.revision, after: ProcessInfo.processInfo.systemUptime)
        let other = await google.ask([tap(200, 620)])!
        expect(other.results[0]["error"] != nil && phone.done.count == 1, "\(other.results)")
        // Nothing planned on this page runs on the next one, also without a point.
        phone.put("home")
        try await Task.sleep(for: .milliseconds(1600))
        for blind in [("scroll", ["direction": "down", "amount": "half"] as [String: Any]), ("type_text", ["text": "hi"])] {
            let pair = await google.ask([("open_app", ["name": "Calculator"]), blind])!
            expect(pair.results[0]["result"] != nil && pair.results[1]["error"] != nil, "\(blind.0) after open_app: \(pair.results)")
        }
        // Nor does a second app, or the rest of a step during which the app changed.
        let apps = await google.ask([("open_app", ["name": "Messages"]), ("open_app", ["name": "Calculator"])])!
        expect(apps.results[0]["result"] != nil && apps.results[1]["error"] != nil, "\(apps.results)")
        try await Task.sleep(for: .milliseconds(1200))
        let half = phone.done.count
        phone.tapped = { _ in
            phone.tapped = nil
            phone.revision += 1
            phone.session.changeView(phone.revision, after: ProcessInfo.processInfo.systemUptime)
        }
        let rest = await google.ask([tap(500, 400), ("type_text", ["text": "hi", "submit": true])])!
        expect(rest.results[1]["error"] != nil && phone.done.count == half + 1, "only the tap: \(rest.results)")
        // A swipe moves what comes after it. More swipes are fine.
        try await Task.sleep(for: .milliseconds(1200))
        let down = ("scroll", ["direction": "down", "amount": "half"] as [String: Any]), swiped = phone.done.count
        let page = await google.ask([down, down, tap(200, 620)])!
        expect(page.results.map { $0["error"] == nil } == [true, true, false] && phone.done.count == swiped + 2, "\(page.results)")
        // Text typed just before a tap may change the spot a little, not a lot.
        phone.typed = { shade in
            phone.capture.latestFrame = Fixture.screen([.init(text: "Search", x: 0.5, y: 0.1)], shade: shade)
            phone.capture.lastFrameAt = ProcessInfo.processInfo.systemUptime
        }
        for (shade, lands) in [(0.77, true), (0.5, false)] {
            phone.capture.latestFrame = Fixture.screen([.init(text: "Search", x: 0.5, y: 0.1)])
            phone.capture.lastFrameAt = ProcessInfo.processInfo.systemUptime
            try await Task.sleep(for: .milliseconds(1600))
            phone.shade = shade
            let entry = await google.ask([("type_text", ["text": "hi"]), tap(500, 600)])!
            expect((entry.results[1]["error"] == nil) == lands, "a tap after typing, shade \(shade): \(entry.results)")
        }
        phone.typed = nil
        phone.put("home")
        try await Task.sleep(for: .milliseconds(1600))
        // The same step sent twice runs once and gets the same answer.
        let once = phone.done.count
        for _ in 0..<2 {
            google.send(["toolCall": ["functionCalls": [["id": "twice", "name": "tap", "args": tap(200, 620).1]]]])
            try await Task.sleep(for: .milliseconds(1200))
        }
        let twice = await google.answer(["twice"], wait: 1)
        expect(phone.done.count == once + 1 && twice?.results[0]["result"] as? String == "ok", "\(String(describing: twice))")
        // While the owner is in Mobile Dive, or the phone isn't ready, nothing runs.
        let before = phone.done.count
        phone.usable = false
        let away = await google.ask([tap(200, 620)])!
        expect(away.results[0]["error"] != nil && phone.done.count == before, "\(away.results)")
        phone.session.close()
        _ = await phone.call!.value
    }

    /// Gemini asks before paying. Only a person answers.
    @MainActor static func owner() async throws {
        let (google, phone) = try await live()
        _ = await google.ask([("open_app", ["name": "Messages"])])!
        let start = phone.done.count, question = ("confirm", ["question": "Pay $12 to Example Cafe?"] as [String: Any])
        // What the owner asked for isn't asked about again.
        let send = await google.ask([tap(850, 850)])!
        expect(send.results[0]["result"] != nil && phone.questions.isEmpty && phone.done.count == start + 1, "\(send.results)")
        phone.reply = false
        let no = await google.ask([question, tap(850, 850)])!
        expect(phone.questions.count == 1 && phone.questions[0].text.contains("Pay $12"), "asked: \(phone.questions)")
        expect((no.results[0]["error"] as? String)?.contains("says no") == true && no.results[1]["error"] != nil && phone.done.count == start + 1, "no means no")
        // Skipped steps stay skipped when they come again, taken back or not.
        let pair: [[String: Any]] = [["id": "ask", "name": "confirm", "args": question.1], ["id": "skipped", "name": "tap", "args": tap(850, 850).1],
                                     ["id": "withdrawn", "name": "tap", "args": tap(850, 850).1]]
        google.send(["toolCall": ["functionCalls": pair], "toolCallCancellation": ["ids": ["withdrawn"]]])
        expect(await google.answer(["ask", "skipped"], wait: 3) != nil, "refused, one taken back")
        for id in ["skipped", "withdrawn"] {
            try await Task.sleep(for: .milliseconds(1100))
            google.send(["toolCall": ["functionCalls": [["id": id, "name": "tap", "args": tap(850, 850).1]]]])
            let again = await google.answer([id], wait: 3)
            expect(again?.results[0]["error"] != nil && phone.done.count == start + 1, "\(id) again: \(String(describing: again))")
        }
        // A step that came in while the question was open goes with the no.
        phone.session.onAsk = { request in
            google.send(["toolCall": ["functionCalls": [["id": "queued", "name": "tap", "args": tap(850, 850).1]]]])
            Task { try? await Task.sleep(for: .milliseconds(300)); phone.session.answer(request.id, false) }
            return true
        }
        _ = await google.ask([question])!
        let queued = await google.answer(["queued"], wait: 3)
        expect(queued?.results[0]["error"] != nil && phone.done.count == start + 1, "queued: \(String(describing: queued))")
        // Nor does one run that had to wait for more than five seconds.
        phone.session.onAsk = { request in
            google.send(["toolCall": ["functionCalls": [["id": "old", "name": "tap", "args": tap(850, 850).1]]]])
            Task { try? await Task.sleep(for: .milliseconds(5200)); phone.session.answer(request.id, true) }
            return true
        }
        _ = await google.ask([question], wait: 8)!
        let old = await google.answer(["old"], wait: 3)
        expect(old?.results[0]["error"] != nil && phone.done.count == start + 1, "old: \(String(describing: old))")
        phone.session.onAsk = { request in
            phone.questions.append(request)
            Task { try? await Task.sleep(for: .milliseconds(150)); phone.session.answer(request.id, true) }
            return true
        }
        let yes = await google.ask([question, tap(850, 850)])!
        expect(yes.results.map { $0["result"] as? String } == ["The owner allows it.", "ok"] && phone.done.count == start + 2, "yes: \(yes.results)")
        // Answered in Mobile Dive: the phone isn't ready until the app is back.
        phone.session.onAsk = { request in
            phone.usable = false
            phone.session.answer(request.id, true)
            Task { try? await Task.sleep(for: .milliseconds(700)); phone.usable = true }
            return true
        }
        let back = await google.ask([question])!
        expect(back.results[0]["result"] as? String == "The owner allows it.", "\(back.results)")
        // The owner speaks up while the question is open.
        phone.session.onAsk = { _ in Task { try? await Task.sleep(for: .milliseconds(150)); google.send(["toolCallCancellation": ["ids": ["gone"]]]) }; return true }
        let count = phone.done.count
        google.send(["toolCall": ["functionCalls": [["id": "gone", "name": "confirm", "args": question.1]]]])
        try await Task.sleep(for: .milliseconds(1500))
        let answered = await google.answer(["gone"], wait: 0.01)
        expect(phone.done.count == count && answered == nil, "taken back")
        phone.session.close()
        _ = await phone.call!.value
    }

    @MainActor static func endings() async throws {
        for (reason, code, rejoin) in [("API key not valid. Please pass a valid API key.", 74, false), ("You exceeded your current quota", 73, false), ("secret words", 73, true)] {
            let google = try FakeGemini(); google.reason = (1008, reason)
            let phone = FakePhone(await google.start())
            phone.dial()
            let fault = await phone.call!.value as? FlightFault
            expect(fault?.code == code && phone.session.mayRejoin == rejoin && !phone.connected, "\(reason): \(String(describing: fault))")
            expect(fault?.trace?.contains("secret") == false && fault?.trace?.hasPrefix("gemini closed 1008") == true, "Google's words stay out of the report")
        }
        // A used-up quota moves the call to the next model. A bad key doesn't.
        let busy = try FakeGemini(); busy.full = ["models/" + GeminiWire.models[0]]
        let moved = FakePhone(await busy.start())
        moved.dial()
        expect(await eventually { moved.connected }, "the next model")
        func asked(_ google: FakeGemini) -> [String] { google.entries.compactMap { ($0.body["setup"] as? [String: Any])?["model"] as? String } }
        expect(asked(busy) == GeminiWire.models.map { "models/" + $0 } && moved.session.mayRejoin, "\(asked(busy))")
        moved.session.close()
        _ = await moved.call!.value
        let refused = try FakeGemini(); refused.reason = (1008, "API key not valid")
        let once = FakePhone(await refused.start())
        once.dial()
        _ = await once.call!.value
        expect(asked(refused).count == 1, "one try with a bad key")
        let (google, phone) = try await live()
        google.hangUp(1001, "")
        expect((await phone.call!.value as? FlightFault)?.code == 73, "a lost call")
        phone.session.close()
        let (_, second) = try await live()
        second.session.close()
        expect(await second.call!.value != nil && !second.session.alive && !second.session.say("hello"), "closed here")
        let missing = GeminiCall { nil }
        do { try await missing.connect(account: GlideAccount(), capture: PhoneCapture(), earlier: nil); expect(false, "no key") }
        catch { expect((error as? FlightFault)?.code == 74, "no key") }
    }

    /// A screen that never rests is still shown, about once every two seconds.
    @MainActor static func video() async throws {
        let (google, phone) = try await live()
        let first = google.pictures.count
        for n in 1...110 { phone.put("home", shift: Double(n % 9) * 17 + 1); try await Task.sleep(for: .milliseconds(35)) }
        let shown = google.pictures.count - first
        expect((1...4).contains(shown), "\(shown) pictures of a video")
        phone.session.close()
        _ = await phone.call!.value
    }
}
