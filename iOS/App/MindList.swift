import Foundation

/// The controls in front as a short list of names. The AI picks one of them in
/// half a second. Reading a picture takes three.
struct MindList {
    static let most = 60
    static let none = "none of these"
    /// What is put in the AI's mouth: that it taps, and then only the name is missing.
    static let start = MindTrail.start + "</summary>\n<tool_call>{\"action_type\":\"", step = "click\",\"element\":\""
    /// What it could do instead of tapping.
    static let kinds = ["click", "status", "answer", "scroll", "input", "navigate", "open", "wait"]
    struct Row: Equatable {
        let item: ControlNames.Item, name: String
        /// Another control has the same name, so the name alone doesn't say which.
        var twin = false
    }
    let rows: [Row]

    /// Nil if there is nothing to pick from. With too many, those with a word of the request come first.
    init?(_ names: ControlNames, for request: String) {
        guard names.ok, let items = names.items else { return nil }
        let asks = Self.asks(request)
        var rows = [Row]()
        for item in items where item.touched && item.chosen != true {
            // An answer is no reason to flip a switch.
            if asks, item.on != nil { continue }
            let name = item.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard name.contains(where: { $0.isLetter || $0.isNumber }), name.range(of: "^(skip|jump) (to |\\w+$)", options: [.regularExpression, .caseInsensitive]) == nil else { continue }
            let row = Row(item: item, name: (item.back == true && !name.lowercased().hasPrefix("back") ? "Back to " : "") + String(name.prefix(70)) + (item.on.map { $0 ? " (on)" : " (off)" } ?? ""))
            if let same = rows.firstIndex(where: { $0.name == row.name }) {
                // A button around a button is one thing. The inner one is meant.
                if rows[same].item.holds(item) { rows[same] = Row(item: item, name: row.name, twin: rows[same].twin) } else if !item.holds(rows[same].item) { rows[same].twin = true }
                continue
            }
            rows.append(row)
        }
        if rows.count > Self.most {
            let wanted = Self.words(request).map { $0.prefix(4) }
            let fits = rows.map { row in let own = Self.words(row.name); return wanted.count { word in own.contains { $0.hasPrefix(word) } } }
            let best = Set(rows.indices.sorted { (-fits[$0], $0) < (-fits[$1], $1) }.prefix(Self.most))
            rows = rows.indices.filter(best.contains).map { rows[$0] }
        }
        guard !rows.isEmpty else { return nil }
        self.rows = rows
    }
    /// What the AI can write, up to the closing quote so that "Apple" isn't the start of "Apple Pay".
    var among: [String] { (rows.map(\.name) + [Self.none]).map { $0 + "\"" } }
    /// `again`: a second look at the same list, from its other end.
    func words(_ trail: String, again: Bool = false) -> String {
        let names = rows.map(\.name)
        return "Elements on the current screen:\n" + ((again ? names.reversed() : names) + [Self.none]).map { "- " + $0 }.joined(separator: "\n") + "\n\n" + trail
    }
    /// The likeliest row, or nil for none of them.
    func pick(_ odds: [Double]) -> (row: Row, sure: Double)? {
        guard odds.count == rows.count + 1, let best = odds.indices.max(by: { odds[$0] < odds[$1] }), best < rows.count, odds[best] > 0 else { return nil }
        return (rows[best], odds[best])
    }

    // MARK: How sure is sure

    /// Sure at once. Of 148 requests on real pages, 57 wanted a tap it had an idea of. These rules took 32 of them and all were right.
    static let sure = 0.9
    /// Sure enough when a second look, with the list the other way round, says the same. One look alone was wrong 4 of 11 times on pages it was never tuned on.
    static let agreed = 0.75
    /// How likely a tap has to be at all. "Scroll down" gets a name too, but no tap.
    static let taps = 0.5
    /// Worth a second look, or enough for a control its owner named.
    static let maybe = 0.4
    /// How likely the request is done. From 60% on it was, 12 of 12 times, and never too early in 30 others.
    /// Looking at a picture for that takes three seconds, and thinking about it nine.
    static let done = 0.65
    /// Enough when the picture says so too.
    static let nearly = 0.3
    static func agree(_ one: (row: Row, sure: Double), _ two: (row: Row, sure: Double)?) -> Bool { two?.row == one.row && (one.sure + (two?.sure ?? 0)) / 2 >= agreed }

    /// "Is silent mode on?" and "Tell me the price" want an answer.
    static func asks(_ request: String) -> Bool {
        request.range(of: "^\\W*((hey|ok|okay|so|and|please|can you|could you)\\W+)*(is|are|was|were|do|does|did|has|have|what|whats|what’s|what's|which|who|when|where|why|how|tell me|read|check (if|whether|what|how))\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// What a request that is only about one switch wants of it.
    static func wants(_ request: String) -> Bool? {
        func has(_ words: String) -> Bool { request.range(of: "\\b(\(words))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        guard !several(request) else { return nil }
        let on = has("(turn|switch|put)\\b.*\\bon|enable|activate"), off = has("(turn|switch|put)\\b.*\\boff|disable|deactivate")
        return on == off ? nil : on
    }
    /// It wants more than one thing.
    static func several(_ request: String) -> Bool { request.range(of: "\\b(and|then|if|until|after|before|every|each|all)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    /// All of the name was said, without what comes after a comma: "Reduce motion" names "Motion", "the night shift page" names "Night Shift, Off".
    static func said(_ label: String, in request: String) -> Bool {
        let name = words(label.split(separator: ",").first.map(String.init) ?? label), all = words(request)
        return name.contains { $0.count > 2 } && name.allSatisfy { one in all.contains { same(one, $0) } }
    }
    static func arrived(_ request: String, _ places: [String]) -> Bool {
        guard request.range(of: "^\\W*((please|can you|could you)\\W+)*(go|open|show|take me|bring up|get me|navigate|switch) ", options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        let wanted = words(request), been = places.flatMap(words)
        return !wanted.isEmpty && wanted.allSatisfy { one in been.contains { same(one, $0) } }
    }
    /// "game" and "Games".
    private static func same(_ a: String, _ b: String) -> Bool { a == b || a.count > 3 && b.count > 3 && (a.hasPrefix(b.dropLast()) || b.hasPrefix(a.dropLast())) }
    private static let small = Set("the a an to of my me i in on at for and is it this that please open show tap turn go with what how much many do does can you could take bring up get navigate switch back page pages screen tab settings setting section".split(separator: " ").map(String.init))
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !small.contains($0) }
    }
}
