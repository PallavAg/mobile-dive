import Foundation

/// What a spoken sentence is, before any model sees it. English only. In other
/// languages every sentence counts as it is.
enum OwnerWords {
    static func plain(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }
    private static let filler = ["yeah", "yep", "yes", "no", "okay", "ok", "um", "umm", "uh", "hmm", "so", "well", "alright", "all right", "now", "please", "hey", "actually",
                                 "can you", "could you", "would you", "will you", "i want you to", "i need you to", "i'd like you to", "go ahead and", "let's", "just", "then", "and"]
    /// Without "Yeah.", "okay, can you" and the like in front.
    static func bare(_ text: String) -> String {
        var rest = text.replacingOccurrences(of: "\u{2019}", with: "'")[...]
        while true {
            rest = rest.drop { !$0.isLetter && !$0.isNumber }
            let low = rest.lowercased()
            guard let word = filler.first(where: { low.hasPrefix($0) && low.dropFirst($0.count).first.map { !$0.isLetter && !$0.isNumber && $0 != "'" } != false }) else { break }
            rest = rest.dropFirst(word.count)
        }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Asked to be certain, speech recognition sometimes takes words back: the
    /// last one, all before a pause, or everything but dots. Then what it
    /// guessed a moment before counts.
    static func sure(_ said: String, guess: String) -> String {
        let a = plain(said), b = plain(guess), lost = b.count - a.count
        func letters(_ text: String) -> Int { text.count { $0.isLetter || $0.isNumber } }
        if letters(said) * 2 < letters(guess) { return guess }
        guard lost > 0 else { return said }
        // While the model works, "Scroll down" ended as "Scroll."
        if Array(b.prefix(a.count)) == a { return guess }
        return Array(b.suffix(a.count)) == a && (lost > 2 || said.hasPrefix("..") || said.hasPrefix("\u{2026}")) ? guess : said
    }

    /// Without the scraps around it. Out of silence, speech recognition likes to
    /// write "to." in front of what is said next.
    static func core(_ text: String) -> String {
        // "Clear the... calculator." has a pause in it, not an end.
        var text = text, from = text.startIndex
        while let gap = text.range(of: "\\s*(?:\\.{2,}|…)\\s+(?=\\S)", options: .regularExpression, range: from..<text.endIndex) {
            // "the... Tap the letter A": a new sentence begins.
            let next = plain(String(text[gap.upperBound...])).first ?? ""
            if commands(next) { from = gap.upperBound; continue }
            let done = text.distance(from: text.startIndex, to: gap.lowerBound)
            text.replaceSubrange(gap, with: " ")
            from = text.index(text.startIndex, offsetBy: done)
        }
        var parts = [Substring](), rest = text[...]
        while let end = rest.range(of: "[.!?…]+\\s+", options: .regularExpression) { parts.append(rest[..<end.upperBound]); rest = rest[end.upperBound...] }
        parts.append(rest)
        func scrap(_ part: Substring) -> Bool { plain(String(part)).count < 3 && kind(String(part), busy: false) == .scrap }
        while parts.count > 1, scrap(parts[0]) { parts.removeFirst() }
        while parts.count > 1, scrap(parts[parts.count - 1]) { parts.removeLast() }
        return parts.joined().trimmingCharacters(in: .whitespaces)
    }

    /// "Scroll down" is often written as something that sounds like it.
    static func mend(_ text: String) -> String {
        text.replacingOccurrences(of: "^\\W*(?:it'?s |it’s |it |just )?(?:s?crawl(?:ed|ing)?|scrawl(?:ed)?|scroll(?:ed)?|scrolls|stroll|school|scold|squirrel)(?: it)? (down|up)\\b", with: "Scroll $1", options: [.regularExpression, .caseInsensitive])
    }

    /// The part in brackets, if the text has this shape.
    static func match(_ shape: String, _ text: String) -> String? {
        guard let found = (try? NSRegularExpression(pattern: shape, options: .caseInsensitive))?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(found.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespaces)
    }
    /// The last word asks for another one, so a short pause isn't the end.
    static func hangs(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines), words = plain(text)
        guard let last = words.last else { return false }
        // "Scroll" on its own waits for a direction, "Tap" for a name.
        if words.count == 1, ["scroll", "tap", "press", "click", "open", "launch", "type", "turn", "switch", "search", "calculate", "find", "show", "swipe", "set", "go"].contains(last) { return true }
        if text.hasSuffix("..") || text.hasSuffix("\u{2026}") || text.hasSuffix(",") { return true }
        if ["and", "or", "then", "to", "the", "a", "an", "of", "for", "with", "from", "my", "your", "into", "because", "called", "saying", "dot", "um", "uh"].contains(last) { return true }
        // "Open apple d" isn't whole. "Tap on K" is.
        if words.count > 1, last.count == 1, last != "i", last.first?.isLetter == true { return !words.contains { ["tap", "press", "click", "hit", "type", "letter", "key"].contains($0) } }
        return ["in", "at", "about", "is", "if", "but"].contains(last) && !text.hasSuffix(".") && !text.hasSuffix("?") && !["log", "sign", "zoom", "check"].contains(words.first ?? "")
    }

    enum Kind { case request, more, scrap }
    private static let verbs: Set<String> = ["open", "launch", "go", "tap", "press", "click", "hit", "hold", "scroll", "swipe", "type", "write", "enter", "search", "find", "look", "show", "see", "play", "pause", "resume",
        "turn", "switch", "set", "change", "send", "text", "message", "call", "facetime", "email", "mail", "reply", "answer", "tell", "ask", "say", "add", "make", "create", "start", "stop", "end", "delete", "remove", "clear",
        "erase", "close", "quit", "exit", "cancel", "undo", "take", "read", "check", "book", "order", "buy", "get", "give", "put", "move", "copy", "paste", "select", "choose", "pick", "share", "save", "download", "install",
        "update", "remind", "wake", "navigate", "use", "try", "do", "continue", "keep", "skip", "next", "back", "mute", "unmute", "record", "translate", "calculate", "post", "like", "follow", "subscribe", "schedule", "dial",
        "enable", "disable", "increase", "decrease", "raise", "lower", "connect", "disconnect", "join", "leave", "finish", "submit", "sign", "log", "visit", "bring", "pull", "refresh", "reload", "zoom", "lock", "help", "want", "need"]
    static func commands(_ word: String) -> Bool { verbs.contains(word) }
    private static let questions: Set<String> = ["what", "what's", "whats", "who", "who's", "when", "when's", "where", "where's", "which", "why", "how", "how's", "is", "are", "does", "do", "did", "can", "could", "will", "would", "should", "has", "have", "am"]
    private static let things: Set<String> = ["dark", "light", "mode", "bluetooth", "wifi", "wi", "airplane", "flashlight", "torch", "volume", "brightness", "timer", "alarm", "camera", "settings", "home", "safari", "low", "focus", "hotspot"]
    private static let joins: Set<String> = ["and", "also", "then", "but", "instead", "saying", "with", "to", "for", "in", "on", "from", "at", "about", "called", "that", "which", "or"]

    /// Speech from the room, half sentences and thinking out loud look nothing
    /// like a request. In a real call each of them ended the one being done.
    static func kind(_ text: String, busy: Bool) -> Kind {
        let raw = plain(text), words = plain(bare(text))
        guard let first = words.first else { return .scrap }
        // "96×159" is one without any verb.
        if case .sum = Direct.read(text, calculator: false) { return .request }
        // "waiting" and "I got" have no verb that asks for anything.
        let asks = verbs.contains(first) || questions.contains(first) && words.count > 1
        if busy, let join = raw.first, joins.contains(join), raw.count > 1, !asks || ["and", "also", "then"].contains(join) { return .more }
        if asks { return busy && words.count < 2 ? .scrap : .request }
        if hangs(text) { return .scrap }
        // "I'm cold, turn up the heat."
        let parts = text.split { ",.;!?".contains($0) }.map { plain(bare(String($0))) }
        if parts.count > 1, parts.contains(where: { $0.count > 1 && verbs.contains($0[0]) }) { return .request }
        if words.count > 2, words.contains(where: verbs.contains) { return thinking(words) ? .scrap : .request }
        if thinking(words) { return .scrap }
        if !busy, words.contains(where: things.contains) { return .request }
        return words.count > (busy ? 7 : 4) ? .request : .scrap
    }
    /// "You do it" means what they said just before.
    static func insists(_ text: String) -> Bool {
        text.range(of: "^\\W*(?:(?:you|just|no|yes|please|can you|go ahead and|then) )*do (?:it|that|this)(?: now| please| for me| again)*\\W*$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    private static func thinking(_ words: [String]) -> Bool {
        let start = words.prefix(3).joined(separator: " ") + " "
        return ["this is ", "that is ", "that's ", "it's ", "it is ", "i got ", "i think ", "i'm ", "i am ", "i was ", "i don't ", "he ", "he's ", "she ", "she's ", "they ", "we ", "you know "].contains { start.hasPrefix($0) }
    }

    /// "And the second one?" only makes sense with what came before. "Open Safari" doesn't need it.
    static func refers(_ text: String) -> Bool {
        let words = plain(text)
        guard let first = words.first, words.count <= 8 else { return false }
        return ["and", "also", "then", "but", "continue", "yes", "yeah", "no", "not", "why", "keep"].contains(first) && !(words.count > 2 && verbs.contains(plain(bare(text)).first ?? "") && !words.contains(where: pointers.contains))
            || words.contains(where: pointers.contains)
    }
    private static let pointers: Set<String> = ["it", "them", "those", "these", "one", "ones", "again", "instead", "too", "same", "other", "another", "more", "else", "there"]
}

/// A web address its owner names. It opens at once, without a tap or a key.
enum WebPlace {
    /// Where a request goes on after its first part.
    static let more = "[,.]? (?:and then|then|and) (?=(?:open|tap|click|press|select|choose|pick|read|tell|show|find|scroll|play|see|check|give|get|summarize|save|share|send|type|write|text|call|email|message|put|add|copy|go) )"
    /// "apple.com", "Apple dot com" or "https://apple.com/mac", and nothing around it.
    static func address(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Apple. dot com" was said with a pause.
        for (said, sign) in [("[.,]? dot ", "."), (" slash ", "/")] { text = text.replacingOccurrences(of: said, with: sign, options: [.regularExpression, .caseInsensitive]) }
        while let last = text.last, ".,!?/".contains(last) { text.removeLast() }
        if let scheme = text.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) { text.removeSubrange(scheme) }
        guard text.utf8.count <= 560, text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && !"\"<>\\^`{|}@".unicodeScalars.contains($0) }) else { return nil }
        let cut = text.firstIndex { "/?#".contains($0) } ?? text.endIndex
        let host = text[..<cut].lowercased(), parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let end = parts.last, parts.allSatisfy({ (1...63).contains($0.count) && $0.first != "-" && $0.last != "-" && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        let known = ["com", "org", "net", "edu", "gov", "app", "dev", "info", "biz", "blog", "shop", "store", "news", "tech", "site", "online", "xyz", "live", "eu", "uk"]
        guard known.contains(String(end)) || end.count == 2 && Locale.Region(end.uppercased()).isISORegion else { return nil }
        return "https://" + host + text[cut...]
    }
    /// "Search Google for cats" and "look up cats online" are a page too.
    static func search(_ words: String) -> String? {
        var rest = OwnerWords.bare(words)
        while let last = rest.last, " .,!?".contains(last) { rest.removeLast() }
        for shape in ["^(?:search|look on|check|ask|use) (?:on )?(?:google|the web|the internet|online) (?:for|about|to find)\\s+(.+)$", "^google\\s+(?!maps|photos|docs|drive|calendar|chrome|home|translate|search)(.+)$",
                      "^(?:search|search for|look up|look for|find) (.+) (?:on google|with google|on the web|on the internet|online|in safari)$"] {
            guard let found = try? NSRegularExpression(pattern: shape, options: .caseInsensitive).firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                  let range = Range(found.range(at: 1), in: rest), let page = results(String(rest[range])) else { continue }
            return page
        }
        return nil
    }
    static func results(_ query: String) -> String? {
        guard let query = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics), !query.isEmpty, query.utf8.count <= 400 else { return nil }
        return "https://www.google.com/search?q=" + query
    }
    /// "Find the price of the latest MacBook Pro", asked on the Home Screen or in
    /// Safari. The results usually say it. In a real call, the AI on the phone
    /// spent three minutes and 45 steps on the shop's own pages instead.
    static func lookup(_ words: String, browser: Bool) -> String? {
        var rest = OwnerWords.bare(words)
        while true {
            while let last = rest.last, " .,!?".contains(last) { rest.removeLast() }
            guard let end = [" please", " for me", " right now", " online"].first(where: { rest.lowercased().hasSuffix($0) }) else { break }
            rest.removeLast(end.count)
        }
        for start in ["open safari and ", "open safari, ", "in safari, ", "in safari "] where rest.lowercased().hasPrefix(start) { rest = OwnerWords.bare(String(rest.dropFirst(start.count))) }
        // These mean the page in front, or more than one thing to do.
        let here: Set<String> = ["this", "that", "it", "its", "these", "those", "here", "page", "link", "button", "tab", "menu", "my", "and", "then"]
        guard !OwnerWords.plain(rest).contains(where: here.contains) else { return nil }
        if let thing = OwnerWords.match("^how much (?:is|are|does|do) (?:the |a |an )?(.+?)(?: costs?)?$", rest) { return results(thing + " price") }
        if browser, let thing = OwnerWords.match("^(?:look up|search for|search up)\\s+(.+)$", rest) { return results(thing) }
        guard let thing = OwnerWords.match("^(?:find(?: out)?|look up|look for|search for|check|get|tell|show|give|what is|what's|whats|what are)(?: me)?(?: the)?\\s+(.+)$", rest),
              thing.range(of: "\\b(?:prices?|costs?|weather|forecast|temperature|address|phone number|opening hours|release date|score|population|exchange rate)\\b", options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return results(thing)
    }
    /// For the list of steps: "apple.com", or what was searched for.
    static func name(_ place: String) -> String {
        guard place.hasPrefix("https://") else { return place }
        guard let query = place.range(of: "/search?q=") else { return String(place.dropFirst(8)) }
        return "Google results for “\(place[query.upperBound...].removingPercentEncoding ?? "")”"
    }
    /// A whole request that asks for one page and nothing more.
    static func asked(_ words: String) -> String? {
        if words.range(of: more, options: [.regularExpression, .caseInsensitive]) == nil, let page = search(words) { return page }
        var rest = OwnerWords.bare(words)
        func cut(_ starts: [String]) -> Bool {
            guard let start = starts.first(where: { rest.lowercased().hasPrefix($0) }) else { return false }
            rest = OwnerWords.bare(String(rest.dropFirst(start.count)))
            return true
        }
        _ = cut(["open safari and ", "open safari, ", "in safari, ", "in safari "])
        guard cut(["open up ", "open ", "go to ", "visit ", "navigate to ", "take me to ", "pull up ", "bring up ", "load ", "show me "]) else { return nil }
        _ = cut(["the website ", "the web page ", "the page ", "the site ", "website "])
        while true {
            while let last = rest.last, " .,!?".contains(last) { rest.removeLast() }
            guard let end = [" please", " for me", " in safari", " on safari", " website"].first(where: { rest.lowercased().hasSuffix($0) }) else { break }
            rest.removeLast(end.count)
        }
        return address(rest)
    }
}
