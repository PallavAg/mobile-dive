import Foundation

/// One step as the model on this phone writes it: a sentence about what it
/// sees and wants, then one action.
struct MindStep {
    /// Its sentence. The next step gets it back as what was done so far.
    var say = ""
    let kind: String
    /// What iOS calls the control it taps, if that is known.
    var name: String?
    private let action: [String: Any]

    init?(_ text: String) {
        func between(_ open: String, _ close: String, _ words: Substring) -> Substring? {
            guard let from = words.range(of: open)?.upperBound else { return nil }
            return words[from..<(words[from...].range(of: close)?.lowerBound ?? words.endIndex)]
        }
        // Thinking can mention an action too. The real one comes after it.
        let rest = text.range(of: "</think>").map { text[$0.upperBound...] } ?? text[...]
        guard let body = between("<tool_call>", "</tool_call>", rest),
              let action = Self.action(String(body)), let kind = action["action_type"] as? String else { return nil }
        self.action = action
        self.kind = kind
        say = between("<summary>", "</summary>", rest).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    }

    /// A step that needed no picture.
    private init(_ kind: String, _ action: [String: Any], say: String) { self.kind = kind; self.action = action; self.say = say }
    static func tap(_ item: ControlNames.Item) -> Self {
        let name = item.label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)
        var step = Self("click", ["coordinate": [NSNumber(value: item.x * 1000), NSNumber(value: item.y * 1000)]], say: item.on.map { "Turn \($0 ? "off" : "on") “\(name)”." } ?? (item.back == true ? "Go back to “\(name)”." : "Tap “\(name)”."))
        step.name = item.label
        return step
    }
    static func told(_ words: String) -> Self { Self("status", ["goal_status": "successful"], say: words) }

    private static func action(_ body: String) -> [String: Any]? {
        if let from = body.firstIndex(of: "{"), let to = body.lastIndex(of: "}"), from < to,
           let whole = (try? JSONSerialization.jsonObject(with: Data(body[from...to].utf8))) as? [String: Any],
           whole["coordinate"] == nil || (whole["coordinate"] as? [NSNumber])?.count == 2 { return whole }
        // Cut short once the place was known, or "[[429,802]]" when it had thought for long.
        guard let kind = OwnerWords.match("\"action_type\"\\s*:\\s*\"(click|double_tap|long_press)\"", body), let place = OwnerWords.match("\"coordinate\"\\s*:\\s*\\[+\\s*(\\d+\\s*,\\s*\\d+)\\s*\\]", body) else { return nil }
        return ["action_type": kind, "coordinate": place.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)).map(NSNumber.init) }]
    }
    private func spot(_ key: String) -> (Double, Double)? {
        guard let pair = action[key] as? [NSNumber], pair.count == 2 else { return nil }
        return (pair[0].doubleValue, pair[1].doubleValue)
    }
    var text: String { action["text"] as? String ?? action["app_name"] as? String ?? "" }

    /// The same step in the words `PhoneMove` reads. Places are in thousandths in both.
    var move: (name: String, arguments: [String: Any]) {
        func at(_ name: String) -> (String, [String: Any]) {
            guard let spot = spot("coordinate") else { return (name, [:]) }
            return (name, ["x": spot.0, "y": spot.1])
        }
        switch kind {
        case "click": return at("tap")
        case "double_tap":
            var (name, fields) = at("tap")
            if !fields.isEmpty { fields["then"] = [fields] }
            return (name, fields)
        case "long_press": return at("press_and_hold")
        case "drag":
            guard let from = spot("start_coordinate"), let to = spot("end_coordinate") else { return ("drag", [:]) }
            return ("drag", ["from_x": from.0, "from_y": from.1, "to_x": to.0, "to_y": to.1])
        case "input_text": return ("type_text", ["text": text])
        case "open_app":
            // There is no app with this name, but iOS has the page.
            return ["search", "spotlight", "spotlight search"].contains(text.lowercased()) ? ("press", ["button": "search"]) : ("open_app", ["name": text])
        case "keyboard_enter": return ("press", ["button": "return"])
        case "navigate_home": return ("press", ["button": "home"])
        case "navigate_back": return ("press", ["button": "back"])
        case "scroll":
            var (_, fields) = at("scroll")
            fields["direction"] = action["direction"] as? String ?? "down"
            fields["amount"] = "half"
            return ("scroll", fields)
        case "wait": return ("wait", ["seconds": 1.2])
        case "answer": return ("reply", ["text": text.isEmpty ? say : text])
        case "status":
            let done = action["goal_status"] as? String != "infeasible"
            return ("reply", ["text": done ? (say.isEmpty ? "Done." : say) : "I couldn’t do that. " + say])
        default: return (kind, [:])
        }
    }
    var ends: Bool { kind == "status" || kind == "answer" }
    /// What it types, or nil.
    var types: String? { kind == "input_text" ? text : nil }
    /// Matching text on screen is no evidence that Return is appropriate.
    static let alreadyVisible = Self("wait", [:], say: "The text is already visible. Continue without typing it again.")

    /// The same thing again: usually a sign that it didn't work the first time.
    func repeats(_ other: Self?) -> Bool {
        guard let other, other.kind == kind, !["scroll", "wait", "answer", "status"].contains(kind) else { return false }
        if let a = spot("coordinate"), let b = other.spot("coordinate") { return abs(a.0 - b.0) < 35 && abs(a.1 - b.1) < 35 }
        return text == other.text
    }

    /// What to ask the owner first. The model never asks by itself, so this goes
    /// by its own sentence. Money always needs a yes. Deleting and sending only
    /// when the request didn't mention it.
    /// "Buy", "Pay now" and the like: named by its owner, it still gets a yes first.
    static func costs(_ name: String) -> Bool { name.range(of: "\\b(pay|buy|purchase|order|checkout|check out|subscribe|donate|transfer)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    func question(for request: String) -> String? {
        guard ["click", "double_tap", "long_press", "keyboard_enter"].contains(kind) else { return nil }
        func has(_ words: String, _ text: String) -> Bool { text.range(of: "\\b(\(words))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        let press = "(tap|click|press|select|choose|hit|confirm|submit|complete|place)\\b.{0,40}\\b"
        if has(press + "(pay|buy|buy now|purchase|place order|order now|place your order|checkout|check out|subscribe|donate|send money|transfer)", say),
           !has("search|look for|find|tab", say) { return say }
        if has(press + "(delete|erase|remove|reset|sign out|log out)", say), !has("delete|erase|remove|clear|reset|trash|cancel|get rid|sign out|log out", request) { return say }
        if has(press + "(send|post|publish|call|share)", say),
           // "What did Maya write?" is no permission to write.
           request.range(of: "^(what|who|when|where|which|did|does|is|are|has|read|show|check|look)\\b", options: [.regularExpression, .caseInsensitive]) != nil
               || !has("send|text|message|tell|reply|answer|email|mail|post|publish|call|ring|share|ask|write|invite|facetime|say|let|dictate|comment", request) { return say }
        return nil
    }
}

/// Keeps one request going: what was asked, what was done, and when it is worth
/// thinking longer. The model itself remembers nothing.
struct MindTrail {
    private(set) var request = ""
    /// The owner's own words, without what was put around them.
    private var own = ""
    private var before: (request: String, answer: String, at: Double)?
    private var steps = [String]()
    /// What was opened and tapped for sure, by its name.
    private var places = [String]()
    private(set) var last: MindStep?
    private var past = [MindStep]()
    private var lastTyped: String?
    /// The owner allowed the one thing that needed it.
    var allowed = false
    /// Steps that only did again what had brought nothing. Looking twice doesn't
    /// help then: in a real call it typed the same words six times and waited
    /// eleven times for a page that was already there.
    private var circles = 0
    var stuck: Bool { circles >= 3 }
    private var rescued = false

    static let start = "</think>\n\n<summary>"

    /// `refers`: "And the second one?" only makes sense with what came before.
    mutating func begin(_ words: String, opened: String?, refers: Bool = false, now: Double) {
        // Cut short by what comes now, which may still mean it.
        if !own.isEmpty { before = (own, "", now) }
        own = String(words.prefix(300))
        request = words
        if let before, now - before.at < 120, refers || before.answer.hasSuffix("?") {
            request = "Earlier I asked: “\(before.request)”" + (before.answer.isEmpty ? "" : " and you answered: “\(before.answer.prefix(200))”") + ". Now I say: \(words)"
        }
        if Self.keys(words) { request += " Tap one key per step." }
        steps = opened.map { ["Opened \($0)."] } ?? []
        places = opened.map { [$0] } ?? []
        last = nil
        past = []
        lastTyped = nil
        allowed = false
        circles = 0
        rescued = false
    }
    /// "And then tap C" while it is at work: what it did so far still counts.
    mutating func goOn(_ words: String) {
        own = String(words.prefix(300))
        request = words + (Self.keys(words) ? " Tap one key per step." : "")
    }
    /// What follows the picture.
    var words: String {
        var lines = steps.enumerated().map { "Step \($0.offset + 1): \($0.element)" }
        // The first steps say how it began, the last where it is.
        if lines.count > 16 { lines = Array(lines.prefix(3) + lines.suffix(12)) }
        return ("Task:\n" + String(request.prefix(1500)) + "\n\nHistory:\n" + lines.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var count: Int { steps.count }
    /// It wants to know something. A name on a button is no answer.
    var asks: Bool { MindList.asks(own) }
    /// The button to the page before looks like a way out to the model whenever nothing else fits.
    var back: Bool { own.range(of: "\\b(back|return|previous|last page)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    /// Its owner said the name of this control, and wants nothing else.
    func named(_ label: String) -> Bool { !MindList.several(own) && MindList.said(label, in: own) }
    /// "Go to the Night Shift page" is over once "Night Shift" was tapped and the page changed. All it names has to be
    /// opened: "Open text size in Accessibility" isn't over after the first of the two.
    var arrived: Bool { last?.name != nil && !stands && !MindList.several(own) && MindList.arrived(own, places) }
    /// "Turn on True Tone": true. Nil if it says neither, or wants more than that.
    var wants: Bool? { MindList.wants(own) }
    /// The last step changed nothing on the screen.
    var stands: Bool { steps.last?.hasSuffix(Self.nothing) == true }
    private static let nothing = "(Nothing on the screen changed.)"
    mutating func did(_ step: MindStep, trouble: String?) {
        switch step.kind {
        case "wait": if last?.kind == "wait", stands || past.suffix(4).count(where: { $0.kind == "wait" }) == 4 { circles += 2 }
        case "scroll": if last?.kind == "scroll", stands { circles += 1 }
        default: if past.contains(where: step.repeats), step.types != nil || !again { circles += 1 }
        }
        last = step
        past.append(step)
        if trouble == nil, let name = step.name { places.append(name) }
        // Its own sentence often says what it is about to do. Read back later,
        // that sounds as if nothing had been typed yet.
        if step.kind != "wait" { lastTyped = trouble == nil ? step.types : nil }
        let typed = (trouble == nil ? step.types : nil).map { " Typed “\($0.prefix(80))”." } ?? ""
        steps.append(String((step.say.isEmpty ? step.kind : step.say).prefix(240)) + typed + (trouble.map { " (\($0))" } ?? ""))
    }
    /// The same tap more than once is what its owner wants.
    private var again: Bool { Self.keys(own) || own.range(of: "\\b(times|twice|again|every|each|all|keep|until)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    /// It typed this already.
    func typed(_ step: MindStep) -> Bool {
        guard let text = step.types, !text.isEmpty else { return false }
        return text == lastTyped
    }
    /// A page that may answer it when it runs in circles in a browser, once.
    /// The steps so far are forgotten, or they would lead it back there.
    mutating func rescue() -> String? {
        guard !rescued, let page = WebPlace.lookup(own, browser: true) ?? past.last(where: { ($0.types ?? "").count > 3 })?.types.flatMap(WebPlace.results) else { return nil }
        rescued = true
        circles = 0
        past = []
        lastTyped = nil
        last = nil
        steps = ["Opened \(WebPlace.name(page))."]
        return page
    }
    /// Why a quick answer deserves a second, slower look. In practice runs on
    /// drawn iPhone pages this took it from 9 to 12 of 12 tasks.
    func doubts(_ step: MindStep?) -> String? {
        guard let step else { return "no step" }
        if step.kind == "status" { return "is it done?" }
        if step.kind == "answer", (step.say + step.text).localizedCaseInsensitiveContains("already") { return "is it already so?" }
        if step.repeats(last) { return "the same step again" }
        // Going round in circles.
        if past.contains(where: step.repeats) { return "it did that before" }
        if step.kind == "scroll", past.count >= 4, past.suffix(4).allSatisfy({ $0.kind == "scroll" }) { return "scrolling on and on" }
        return step.kind == "wait" && last?.kind == "wait" && (stands || past.suffix(3).allSatisfy { $0.kind == "wait" } && past.count > 2) ? "still waiting" : nil
    }
    /// Done without the model, which only has to go on from there.
    mutating func already(_ parts: [String]) { steps += parts.map { "Done: " + $0 } }
    /// The step before this picture changed nothing.
    mutating func stood() {
        guard let end = steps.indices.last, last != nil, !steps[end].hasSuffix(")") else { return }
        steps[end] += " " + Self.nothing
    }
    mutating func end(_ answer: String, now: Double) {
        before = (own, answer, now)
        own = ""
    }
    /// It once tapped one key for "type 89" and called that done.
    private static func keys(_ words: String) -> Bool {
        words.range(of: "\\d{2}", options: .regularExpression) != nil
            && words.range(of: "\\b(type|enter|dial|press|calculat\\w*|keypad|plus|minus|times|divided)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// "Tap on AC" is over with that tap. Another look would take seconds.
    var single: Bool {
        let words = OwnerWords.plain(OwnerWords.bare(own))
        // "Tap A, then B" is over with the second.
        if let chain = Direct.chain(own, calculator: false), chain.allSatisfy({ if case .tap = $0.way { true } else { false } }), steps.count >= chain.count, past.allSatisfy({ $0.kind == "click" }) { return true }
        if back, words.count <= 3, steps.count == 1, last?.name != nil { return true }
        return steps.count == 1 && words.count <= 8 && ["tap", "press", "click", "hit"].contains(words.first ?? "")
            && !words.contains { ["and", "then", "until", "twice", "times", "all", "every", "each"].contains($0) } && !Self.keys(own)
    }

    enum Whole { case hangUp, stop, takenBack, request }
    /// Short sentences about the call itself, in English.
    static func reads(_ words: String) -> Whole {
        let plain = words.lowercased().filter { $0.isLetter || $0 == " " }.split(separator: " ").joined(separator: " ")
        if ["hang up", "end the call", "end call", "stop the call", "goodbye", "bye", "bye bye", "stop listening", "stop mobile dive"].contains(plain) { return .hangUp }
        let stops = ["stop", "stop it", "stop that", "no stop", "no no", "cancel", "cancel that", "never mind", "nevermind", "forget it"]
        if stops.contains(plain) { return .stop }
        // "Tap on the letter A. No, stop."
        let last = words.split { ".!?".contains($0) }.last { $0.contains(where: \.isLetter) }.map { OwnerWords.plain(String($0)).joined(separator: " ") } ?? ""
        if last != plain, stops.contains(last) { return .takenBack }
        return .request
    }
}
