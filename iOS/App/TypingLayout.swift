import Foundation

/// iOS interprets physical key positions using the active hardware layout.
/// Only the owner selects a layout. Commands always carry text, never HID usages.
struct TypingLayout: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let keys: [String: [UInt16]]
    private var chosen = false
    private enum CodingKeys: String, CodingKey { case id, name, keys }

    static let preference = "flight.keyboardLayout"
    static let defaultID = "en-t-k0-osx"
    static let screen = Self(id: "screen", name: "On-screen keyboard", keys: [:])
    static let layouts: [Self] = {
        guard let file = Bundle.main.url(forResource: "KeyboardLayouts", withExtension: "json"),
              let data = try? Data(contentsOf: file),
              let maps = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return maps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    static func selected(_ id: String) -> Self {
        guard var layout = layouts.first(where: { $0.id == id }) else { return screen }
        layout.chosen = true
        return layout
    }

    /// Language doesn't identify the hardware layout in another app. Without
    /// an owner choice, avoid sending US key positions on non-English phones.
    static func preferred(_ id: String?, language: String? = Locale.preferredLanguages.first) -> Self {
        if let id, !id.isEmpty { return selected(id) }
        guard let language, Locale.Language(identifier: language).languageCode == .english else { return screen }
        return layouts.first { $0.id == defaultID } ?? screen
    }
    static var current: Self {
        preferred(UserDefaults.standard.string(forKey: preference))
    }

    /// Command and the physical US A key can mean Command-Q on AZERTY.
    /// Keep that chord unavailable unless the owner chose a matching map.
    var canSelectAll: Bool { chosen && keys["a"] == [0x04] }

    /// Keep a dead key and its base letter together. Never type a partial match.
    func strokes(for text: String) -> [UInt16]? {
        var result = [UInt16]()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            guard let sequence = keys[String(scalar)] else { return nil }
            result += sequence
        }
        return result.isEmpty ? nil : result
    }

    /// Goes into the prompt, so it stays short.
    func instructions(selectAll: String) -> String {
        let entry = id == Self.screen.id
            ? "Tap the keys and suggestions of the keyboard on screen. If none shows, ask the owner to open it."
            : "Typing uses the \(name) layout. If it fails or the visible layout differs, use the keys on screen."
        let selection = canSelectAll
            ? "To select the entire focused field, use \(selectAll)."
            : "To select the entire focused field, hold the text and tap Select All in its menu."
        return "\(entry) Keep the requested language, spelling and accents. \(selection) For part of the text, hold a word and drag the selection handles. Check the highlight on a new screen before deleting or replacing text."
    }
    /// Why a text wasn't typed. Nothing is typed unless all of it can be.
    func refusal(_ text: String) -> String {
        if id == Self.screen.id { return "Nothing was typed. Tap the keys on the visible keyboard." }
        let missing = text.precomposedStringWithCanonicalMapping.filter { $0 != "\n" && strokes(for: String($0)) == nil }
        guard !missing.isEmpty else { return "This text can't be typed." }
        let letters = missing.prefix(6).map(String.init).joined(separator: " ")
        return "Nothing was typed. The \(name) keyboard doesn't have \(letters). Use the keyboard on screen and preserve the original spelling."
    }
}
