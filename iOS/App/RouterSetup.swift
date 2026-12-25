import Foundation

/// A model that looks at the screen and picks the steps.
struct RouterModel: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var maker: String
    /// Claude and GPT count in pixels of the picture, others in thousandths.
    var pixels: Bool
    /// How much it thinks before a step. Thinking costs time on every one.
    var effort = "low"
    /// GPT sends one step at a time, so its tap can carry the next ones along.
    var chains: Bool?
    /// OpenRouter's `reasoning` setting as JSON, and more settings such as a faster tier.
    var reasoning: String?
    var extra: String?
    /// Our own test, if it took part: seconds to choose a step, requests done
    /// right out of `trials`, and what ten requests cost in US cents.
    var pace: Double?
    var passed: Int?
    var cents: Double?

    /// OpenRouter puts the maker first, as in `openai/gpt-6.1-terra`. Everything
    /// about a request follows from this, so a key can't reach the wrong service.
    var service: RouterService { id.contains("/") ? .openRouter : .claude }

    /// One the owner named.
    static func named(_ id: String) -> Self {
        let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count > 1 { return Self(id: id, name: parts[1], maker: parts[0].capitalized, pixels: counted(id), chains: chained(id)) }
        let name = id.split(separator: "-").map(\.capitalized).joined(separator: " ")
        return Self(id: id, name: name, maker: "Anthropic", pixels: counted(id))
    }
    static func counted(_ id: String) -> Bool { ["claude-", "anthropic/", "openai/"].contains { id.hasPrefix($0) } }
    static func chained(_ id: String) -> Bool? { id.hasPrefix("openai/") ? true : nil }
}

/// The owner's own request settings, on top of whichever model is chosen.
/// Nil keeps ours.
struct RouterTuning: Codable, Equatable, Sendable {
    enum Thinking: String, Codable, CaseIterable, Identifiable, Sendable {
        case low, medium, high
        var id: String { rawValue }
    }
    var thinking: Thinking?
    /// The longest side of the picture. Bigger is easier to read and slower.
    var side: Int?
    /// Whether taps count in pixels of the picture or in thousandths of it.
    var pixels: Bool?
    /// Added to the instructions, and JSON added to every request.
    var words: String?
    var json: String?

    /// The phone's keyboard likes to write curly quotes.
    static func object(_ json: String?) -> [String: Any]? {
        guard let json else { return nil }
        let plain = json.replacingOccurrences(of: "[\u{201C}\u{201D}]", with: "\"", options: .regularExpression)
        return try? JSONSerialization.jsonObject(with: Data(plain.utf8)) as? [String: Any]
    }
    var changes: Int {
        [thinking != nil, side != nil, pixels != nil, words?.isEmpty == false, Self.object(json)?.isEmpty == false].count { $0 }
    }
}

/// What acts and how eager it is.
struct RouterSetup: Codable, Equatable, Sendable {
    var hands: RouterModel
    /// Think as soon as the owner seems to have finished, and open a named app
    /// while they are still talking.
    var eager = true
    /// Do "Open Maps" or "Go home" without a model.
    var instant = true
    /// Optional, so a setup saved by an earlier build still opens.
    private var tuned: RouterTuning?
    var tuning: RouterTuning {
        get { tuned ?? RouterTuning() }
        set { tuned = newValue == RouterTuning() ? nil : newValue }
    }
    init(hands: RouterModel) { self.hands = hands }
    /// How many of the settings under Advanced its owner has changed.
    var changes: Int { tuning.changes + (eager ? 0 : 1) + (instant ? 0 : 1) }

    /// Everything in a request but its words, picture and tools.
    func options(for hands: RouterModel) -> [String: Any] {
        if hands.service == .openRouter { return routed(hands) }
        let effort = tuning.thinking?.rawValue ?? hands.effort
        // Thoughts count toward the length of an answer.
        var body: [String: Any] = ["model": hands.id, "stream": true, "max_tokens": effort == "low" ? 4096 : 16_000, "output_config": ["effort": effort]]
        for (key, value) in RouterTuning.object(tuning.json) ?? [:] where !["messages", "tools", "system", "stream"].contains(key) { body[key] = value }
        return body
    }

    private func routed(_ hands: RouterModel) -> [String: Any] {
        // Only providers that keep nothing, and the quickest of them.
        var body: [String: Any] = [
            "model": hands.id, "stream": true, "temperature": 0, "max_tokens": 1200, "tool_choice": "auto",
            "provider": ["sort": "latency", "data_collection": "deny"], "usage": ["include": true],
        ]
        func add(_ json: String?) {
            for (key, value) in RouterTuning.object(json) ?? [:] where !["messages", "tools", "stream"].contains(key) {
                // Naming a provider shouldn't lose the rest of our rules for them.
                if key == "provider", let old = body[key] as? [String: Any], let new = value as? [String: Any] { body[key] = old.merging(new) { $1 } } else { body[key] = value }
            }
        }
        add(hands.extra)
        body["reasoning"] = RouterTuning.object(hands.reasoning)
        if let thinking = tuning.thinking {
            body["reasoning"] = ["effort": thinking.rawValue]
            // Thoughts count toward the length of an answer.
            if thinking != .low { body["max_tokens"] = 8000 }
        }
        add(tuning.json)
        return body
    }

    /// Each service keeps a setup of its own, so switching loses nothing.
    private static func slot(_ service: RouterService) -> String { service == .claude ? "router-setup" : "router-setup.openrouter" }
    @MainActor private static var kept = [RouterService: Self]()
    static func first(_ service: RouterService) -> Self { Self(hands: (service == .claude ? Preset.balanced : .fastest).model(service)) }
    @MainActor static func saved(_ service: RouterService) -> Self {
        if let setup = kept[service] { return setup }
        let read = UserDefaults.standard.data(forKey: slot(service)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
        var setup = read.flatMap { $0.hands.service == service ? $0 : nil } ?? first(service)
        // Tested models keep the settings this version of the app ships.
        if let known = RouterModel.tested(service).first(where: { $0.id == setup.hands.id }) { setup.hands = known }
        kept[service] = setup
        return setup
    }
    @MainActor func save() {
        let service = hands.service
        Self.kept[service] = self
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.slot(service))
    }

    /// Three places between fast and careful.
    enum Preset: Int, CaseIterable, Identifiable, Sendable {
        case fastest, balanced, careful
        var id: Int { rawValue }
    }
    var preset: Preset? { Preset.allCases.first { $0.model(hands.service).id == hands.id } }
}

/// The last call, in numbers only. Shown to its owner, kept on this phone.
struct RouterTally: Codable, Equatable, Sendable {
    var model: String
    var ended = Date()
    var requests = 0, steps = 0
    /// From the end of the owner's voice to the first step, and from step to step.
    var first: Double?
    var each: Double?
    var dollars = 0.0

    private static let slot = "router-tally"
    static var last: Self? {
        get { UserDefaults.standard.data(forKey: slot).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: slot) }
    }
    static func middle(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }
}
