import Foundation

/// iOS interprets physical key positions using the active hardware layout.
/// Only the owner selects a layout. Commands always carry text, never HID usages.
struct TypingLayout: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let keys: [String: [UInt16]]

    static let preference = "flight.keyboardLayout"
    static let usID = "en-t-k0-osx"
    static let screen = Self(id: "screen", name: "On-screen keyboard", keys: [:])
    /// Types each text on the keyboard of its own language, from those this iPhone has.
    /// The model sees which one is on screen and moves to the right one first.
    static let automatic = Self(id: "auto", name: "Automatic", keys: [:])
    static let defaultID = automatic.id
    /// The languages of this iPhone's keyboards, as last seen on the main thread.
    static let seen = "flight.keyboards"
    static let layouts: [Self] = {
        guard let file = Bundle.main.url(forResource: "KeyboardLayouts", withExtension: "json"),
              let data = try? Data(contentsOf: file),
              let maps = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return maps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    static func selected(_ id: String) -> Self {
        id == automatic.id ? automatic : layouts.first { $0.id == id } ?? screen
    }
    /// The keyboards this iPhone has, in its own order: "en_US@sw=QWERTY;hw=Automatic" or "he-IL".
    /// iOS keeps the list for every app. What UIKit said last is the fallback.
    static var keyboards: [String] {
        let own = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        return own.isEmpty ? UserDefaults.standard.stringArray(forKey: seen) ?? [] : own
    }
    /// One layout for each keyboard language that has one: the region's own, or the
    /// language's. Emoji, Chinese and others have none. With nothing known, a US keyboard.
    static func maps(for keyboards: [String]) -> [Self] {
        var found = [Self]()
        for keyboard in keyboards {
            let parts = keyboard.prefix { $0 != "@" }.split { $0 == "_" || $0 == "-" }.map(String.init)
            guard let language = parts.first?.lowercased() else { continue }
            let wanted = (parts.count > 1 ? [language + "-" + parts[1].uppercased()] : []) + [language]
            guard let layout = wanted.lazy.compactMap({ tag in layouts.first { $0.id == tag + "-t-k0-osx" } }).first,
                  !found.contains(where: { $0.id == layout.id }) else { continue }
            found.append(layout)
        }
        return found.isEmpty ? layouts.filter { $0.id == usID } : found
    }
    /// The layouts a text may be typed on, the first that has all of it.
    var maps: [Self] { id == Self.automatic.id ? Self.maps(for: Self.keyboards) : [self] }
    /// The one layout a text is typed on. The model is told the same rule, so it can
    /// show that keyboard first: the first in the phone's order that has all of the text.
    static func pick(_ text: String, among maps: [Self]) -> Self? {
        maps.first { $0.strokes(for: text) != nil }
    }
    func pick(_ text: String) -> Self? { Self.pick(text, among: maps) }
    static var current: Self {
        selected(UserDefaults.standard.string(forKey: preference) ?? defaultID)
    }

    /// Keep a dead key and its base letter together. Never type a partial match.
    func strokes(for text: String) -> [UInt16]? {
        if id == Self.automatic.id { return pick(text)?.strokes(for: text) }
        var result = [UInt16]()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            guard let sequence = keys[String(scalar)] else { return nil }
            result += sequence
        }
        return result.isEmpty ? nil : result
    }

    /// What the model has to know to show the right keyboard: `pick`, in words.
    static func rule(_ maps: [Self]) -> String {
        guard maps.count > 1 else { return "" }
        return "This phone has these keyboards: \(maps.map(\.name).joined(separator: ", ")). A text is typed on the first of them that has all its letters, so numbers and plain punctuation go on \(maps[0].name). Show that keyboard before typing, and send one language at a time. "
    }
    /// Goes into the prompt, so it stays short.
    var instructions: String {
        if id == Self.screen.id {
            return "To type, tap the keys and suggestions of the keyboard on screen. If none shows, ask the owner to open it."
        }
        if id == Self.automatic.id {
            return Self.rule(maps) + "If text can't be typed, tap its keys on the keyboard on screen."
        }
        return (id == Self.usID ? "" : "Text is typed on a \(name) keyboard. ") + "If text can't be typed, tap its keys on the keyboard on screen."
    }
    /// iOS reads keys through the language an app last used, so English keys can
    /// come out as Hebrew. Only the picture shows it. `press` names the step that
    /// moves to the phone's next keyboard language. On an iPhone Duo with iOS 27.2
    /// the keyboard on screen changed with it, and the model read its language.
    func mending(_ press: String) -> String {
        id == Self.screen.id ? "" : " Before typing, look at the keyboard on screen. If its letters aren't in the language of your text, use \(press) first, which moves it to the phone's next language, and look again. If typed text still comes out in another alphabet than you sent, use \(press) once, erase what came out wrong and type it again. A phone can have three or more languages, so try up to three times before tapping the keys on screen."
    }
    /// Why a text wasn't typed. Nothing is typed unless all of it can be.
    func refusal(_ text: String) -> String { refusal(text, among: maps) }
    func refusal(_ text: String, among known: [Self]) -> String {
        let plain = text.precomposedStringWithCanonicalMapping.filter { $0 != "\n" }
        if id == Self.automatic.id {
            let lost = plain.filter { letter in !known.contains { $0.strokes(for: String(letter)) != nil } }
            guard lost.isEmpty else {
                return "Nothing was typed. This iPhone's keyboards don't have \(lost.prefix(6).map(String.init).joined(separator: " ")). Use plain letters if that is just as good, or tap the keys on screen."
            }
            guard !plain.isEmpty, Self.pick(plain, among: known) == nil else { return "This text can't be typed." }
            return "Nothing was typed. This text is in more than one language. Send each language's part on its own, and move the keyboard to that language first."
        }
        let missing = plain.filter { strokes(for: String($0)) == nil }
        guard !missing.isEmpty else { return "This text can't be typed." }
        let letters = missing.prefix(6).map(String.init).joined(separator: " ")
        return "Nothing was typed. The \(name) keyboard doesn't have \(letters). Use plain letters if that is just as good, or tap the keys on screen."
    }
}
