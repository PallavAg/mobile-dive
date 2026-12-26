import Foundation

/// Requests that need no model, in English: a control by its name, a sum, one
/// setting. They take a second where the AI on this phone takes five for every
/// step. Whatever doesn't fit exactly still goes to the AI.
enum Direct: Equatable {
    /// A control that is on the screen now.
    case tap(String)
    /// Keys of Calculator, while it is open.
    case keys(String)
    case sum(Sum)
    case set(PhoneSetting, on: Bool)
    /// A page of Settings: its name and address.
    case page(String, String)

    static func read(_ words: String, calculator: Bool) -> Self? {
        var plain = OwnerWords.bare(words).lowercased()
        while let last = plain.last, " .,!?".contains(last) { plain.removeLast() }
        for extra in [" please", " for me", " now"] where plain.hasSuffix(extra) { plain.removeLast(extra.count) }
        guard !plain.isEmpty, plain.count < 90 else { return nil }
        if let sum = Sum(plain) { return .sum(sum) }
        if calculator, let keys = keys(plain) { return .keys(keys) }
        if let (setting, on) = PhoneSetting.asked(plain) { return .set(setting, on: on) }
        if let page = PhoneSetting.page(plain) { return .page(page.0, page.1) }
        guard var name = OwnerWords.match("^(?:tap|click|press|hit|touch|select|choose|open|go to|show me)(?: on)?(?: the| my)? (.+)$", plain) else { return nil }
        // "Tap the letter K" and "tap the Done button".
        if let inner = OwnerWords.match("^(?:letter|number|word|button|link|tab|key) (.+)$", name) ?? OwnerWords.match("^(.+?) (?:button|link|tab|icon|row|option|key)$", name) { name = inner }
        let parts = OwnerWords.plain(name)
        guard (1...6).contains(parts.count), !parts.contains(where: { ["and", "then", "until", "twice", "times", "all", "every", "each", "it", "that", "this", "one", "first", "second", "third", "last", "next", "in", "under", "below", "above", "for", "with"].contains($0) }) else { return nil }
        return .tap(name)
    }
    /// "Tap A, then the letter B": each part as its own request, or nil if one
    /// of them needs the model.
    static func chain(_ words: String, calculator: Bool) -> [(words: String, way: Direct?)]? {
        let marked = OwnerWords.bare(words).replacingOccurrences(of: "[,.]?\\s+(?:and then|then|after that|and)\\s+|,\\s+", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
        let parts = marked.split(separator: "\u{1}").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .,!")) }.filter { !$0.isEmpty }
        guard (2...5).contains(parts.count) else { return nil }
        var calculator = calculator, found = [(words: String, way: Direct?)]()
        for part in parts {
            var part = part
            let verb = OwnerWords.plain(part).first ?? ""
            // "Tap A and B" taps both.
            if case .tap = found.last?.way, !OwnerWords.commands(verb) { part = "tap " + part }
            if let way = read(part, calculator: calculator) { found.append((part, way)); continue }
            guard let gestures = PhoneMove.instant(part), !calculator || !gestures.contains(where: { $0.types }) else { return nil }
            if case .open(let app) = gestures.first { calculator = app == "calculator" }
            found.append((part, nil))
        }
        return found
    }
    private static func keys(_ plain: String) -> String? {
        if OwnerWords.match("^((?:clear|reset|erase)(?: the calculator| the screen| the display| it| everything| all| that)?)$", plain) != nil { return "CC" }
        guard var rest = OwnerWords.match("^(?:type|enter|tap|press|hit|click|input|put in|dial)(?: on)?(?: the)? (.+)$", plain) else { return nil }
        let names = ["ac": "C", "a c": "C", "c": "C", "clear": "C", "all clear": "C", "equals": "=", "equal": "=", "percent": "%", "point": ".", "decimal point": ".", "plus": "+", "minus": "-", "times": "*", "multiply": "*", "divide": "/", "divided by": "/"]
        for end in [" button", " key", " sign"] where rest.hasSuffix(end) { rest.removeLast(end.count) }
        if let key = names[rest] { return key }
        guard let written = Sum.written(rest), written.count <= 24 else { return nil }
        return written
    }
}

/// "Calculate 12 times 504". A small model gets sums wrong, a phone doesn't.
struct Sum: Equatable {
    /// The keys for it: "12*504".
    let keys: String
    let answer: String
    /// Its owner wants to see it in Calculator.
    let shown: Bool

    /// With the sum, so its owner hears what was understood.
    var told: String {
        keys.replacingOccurrences(of: "*", with: " × ").replacingOccurrences(of: "/", with: " ÷ ").replacingOccurrences(of: "+", with: " + ")
            .replacingOccurrences(of: "(?<=[\\d%])-", with: " − ", options: .regularExpression) + " = " + answer
    }

    init?(_ plain: String) {
        var rest = plain
        var shown = false
        for place in [" in the calculator", " on the calculator", " with the calculator", " in calculator", " using the calculator", " using calculator"] where rest.hasSuffix(place) { rest.removeLast(place.count); shown = true }
        for end in [" equal", " equals", " make"] where rest.hasSuffix(end) { rest.removeLast(end.count) }
        guard let sum = OwnerWords.match("^(?:calculate|compute|work out|solve|do|to|try|what about|how about|what is|what's|whats|how much is|how much are|what does|tell me)?\\s*(.+)$", rest),
              let keys = Self.written(sum), keys.dropFirst().contains(where: { "+-*/%".contains($0) }), let value = Self.solve(keys) else { return nil }
        self.keys = keys
        self.shown = shown
        answer = value.formatted(.number.precision(.fractionLength(0...8)).locale(Locale(identifier: "en_US")))
    }
    /// Digits and signs only, or nil if there is anything else in it.
    static func written(_ words: String) -> String? {
        var text = " " + words.lowercased() + " "
        for (said, sign) in [("multiplied by", "*"), ("divided by", "/"), ("times", "*"), ("plus", "+"), ("minus", "-"), ("over", "/"), ("percent of", "%*"), ("per cent of", "%*"), ("percent", "%"), ("point", ".")] {
            text = text.replacingOccurrences(of: " " + said + " ", with: " " + sign + " ")
        }
        text = text.replacingOccurrences(of: "% of ", with: "%*").replacingOccurrences(of: "(?<=\\d) ?x ?(?=\\d)", with: "*", options: .regularExpression)
        for (sign, key) in ["×": "*", "÷": "/", "−": "-", "–": "-"] { text = text.replacingOccurrences(of: sign, with: key) }
        let names = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]
        for (value, name) in names.enumerated() { text = text.replacingOccurrences(of: " \(name) ", with: " \(value) ") }
        text = text.replacingOccurrences(of: "(?<=\\d),(?=\\d{3}(?!\\d))", with: "", options: .regularExpression)
        // "500 for" is how 504 is sometimes written down.
        for (sound, digit) in [("for|4", "4"), ("to|too|2", "2"), ("ate|8", "8"), ("won|1", "1")] { text = text.replacingOccurrences(of: "(\\d*[1-9]0)0 (?:\(sound)) ", with: "$1\(digit) ", options: .regularExpression) }
        // Two numbers side by side are no sum.
        guard text.range(of: "\\d\\s+\\d", options: .regularExpression) == nil else { return nil }
        let keys = text.filter { $0 != " " }
        return !keys.isEmpty && keys.allSatisfy { "0123456789.+-*/%".contains($0) } && keys.contains(where: \.isNumber) ? keys : nil
    }
    static func solve(_ keys: String) -> Decimal? {
        var numbers = [Decimal](), signs = [Character](), digits = ""
        func close() -> Bool {
            guard digits.filter({ $0 == "." }).count < 2, let value = Decimal(string: digits) else { return false }
            numbers.append(value)
            digits = ""
            return true
        }
        for key in keys {
            if key.isNumber || key == "." { digits.append(key); continue }
            if key == "%" { guard close(), let last = numbers.popLast() else { return nil }; numbers.append(last / 100); continue }
            if key == "-", digits.isEmpty, numbers.count == signs.count { digits = "-"; continue }
            if !digits.isEmpty { guard close() else { return nil } }
            guard numbers.count == signs.count + 1 else { return nil }
            signs.append(key)
        }
        if !digits.isEmpty { guard close() else { return nil } }
        guard numbers.count == signs.count + 1, !signs.isEmpty || keys.contains("%") else { return nil }
        // Times and divided come first.
        var total = [numbers[0]], left = [Character]()
        for (sign, next) in zip(signs, numbers.dropFirst()) {
            switch sign {
            case "*": total[total.count - 1] *= next
            case "/": guard next != 0 else { return nil }; total[total.count - 1] /= next
            default: left.append(sign); total.append(next)
            }
        }
        return zip(left, total.dropFirst()).reduce(total[0]) { $1.0 == "+" ? $0 + $1.1 : $0 - $1.1 }
    }
}
