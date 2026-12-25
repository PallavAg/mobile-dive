import Foundation

/// A step Skydive won't take without its owner's yes. Only a person answers.
/// Nothing here, on a timer or in a default ever answers yes for them.
struct OwnerAsk: Equatable, Identifiable, Sendable {
    let id: UUID
    /// Skydive's own words, on one line and shortened. Shown, never stored.
    let text: String

    init(_ command: [String: Any], id: UUID = UUID()) {
        self.id = id
        func line(_ key: String) -> String {
            let words = (command[key] as? String ?? "").unicodeScalars
                .map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) }
            return String(words).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        var parts = [String]()
        for key in ["title", "prompt", "text", "message", "description", "action", "body", "detail", "reason"] {
            let part = line(key)
            if !part.isEmpty, parts.count < 2, !parts.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                parts.append(part)
            }
        }
        let whole = parts.joined(separator: parts.first?.last.map { ".?!:".contains($0) } == true ? " " : ". ")
        text = whole.isEmpty ? "Take the next step on this screen." : whole.count > 240 ? String(whole.prefix(239)) + "…" : whole
    }
}

/// Whether a call may end without its owner asking for it.
struct CallLine {
    /// Skydive's last words were a question, and nothing has followed yet.
    private(set) var waiting = false
    /// A message that withdraws an open question: a cancel, or the end.
    static func takesBack(_ message: Data) -> Bool {
        guard ["computer.confirm.cancel", "closed\""].contains(where: { message.range(of: Data($0.utf8)) != nil }),
              let body = try? JSONSerialization.jsonObject(with: message) as? [String: Any] else { return false }
        if ["session.closed", "closed", "computer.confirm.cancel"].contains(body["type"] as? String) { return true }
        return (body["updates"] as? [[String: Any]] ?? []).contains {
            ($0["command"] as? [String: Any])?["type"] as? String == "computer.confirm.cancel"
        }
    }
    private var refused = 0

    mutating func said(_ text: String, question: Bool) { waiting = question }
    /// An answer, or Skydive working again.
    mutating func moved() { waiting = false; refused = 0 }
    /// Hanging up right after a question would cut its owner off.
    mutating func mayHangUp() -> Bool {
        guard waiting, refused < 2 else { return true }
        refused += 1
        return false
    }
}

/// What the owner says while a question waits. Out loud, only a no counts: a
/// yes needs a tap, so that nothing the phone plays can allow a step.
enum SpokenAnswer {
    /// `yes` is anything that could be meant as one. It only gets a reminder to tap.
    case no, yes, other

    static func read(_ text: String, to question: String) -> Self {
        let words = split(text)
        guard let first = words.first else { return .other }
        // These end the request, and a correction changes it.
        if ["stop", "cancel", "never", "nevermind", "forget"].contains(first) { return .other }
        if words.contains(where: ["instead", "but", "actually", "wait", "except", "rather"].contains) { return .other }
        if ["no", "nope", "nah", "don't"].contains(first), !(words.count > 1 && ["problem", "problems", "worries"].contains(words[1])) {
            return words.count <= 4 ? .no : .other
        }
        if words.contains(where: ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "allow", "allowed", "approve", "approved", "confirm", "confirmed", "fine", "alright", "please", "proceed"].contains) { return .yes }
        let line = " " + words.joined(separator: " ") + " "
        if ["go ahead", "do it", "do that", "you can", "you may", "go for it", "sounds good", "that's right", "no problem", "no worries"].contains(where: { line.contains(" " + $0 + " ") }) { return .yes }
        // Another language, or the step itself said again.
        if words.count <= 2, text.count <= 16 { return .yes }
        let asked = Set(split(question).filter { $0.count > 3 }), same = Set(words).intersection(asked)
        return !asked.isEmpty && same.count * 2 >= min(asked.count, Set(words.filter { $0.count > 3 }).count) && !same.isEmpty ? .yes : .other
    }
    private static func split(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }
}
