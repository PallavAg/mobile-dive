// Decides when the owner has finished a sentence.
import Foundation

/// Apple's recognizer writes words as they come but doesn't say when a sentence
/// is over. That is when the voice stops and the words stop with it.
struct EarsTurn {
    private var settled = "", guess = ""
    private var quiet = 0.0, still = 0.0, over = false
    var text: String { settled + guess }

    /// A guess replaces the one before. Final words stay.
    mutating func wrote(_ words: String, final: Bool) {
        let before = text
        if final { settled += words; guess = "" } else { guess = words }
        if text != before { still = 0 }
    }
    /// True once, when the sentence is over.
    mutating func heard(loud: Bool, seconds: Double) -> Bool {
        quiet = loud ? 0 : quiet + seconds
        still += seconds
        guard !over, text.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        // Music and traffic never go quiet. There, only the words say it.
        // Long enough to stop and think in the middle of a sentence.
        over = quiet >= 0.8 && still >= 0.3 || still >= 1.5
        return over
    }
    /// It can end again, now that the one before has been taken.
    mutating func reopen() { over = false }
    /// Takes the sentence and starts the next one.
    mutating func take() -> String {
        defer { settled = ""; guess = ""; over = false; still = 0 }
        // The pause before a sentence can leave a comma or dots in front of it.
        return String(text.drop { $0.isWhitespace || ",.…;:!?".contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Keeps sentences apart on one line of sound. Results come late, can be revised
/// and can cover the end of one sentence and the start of the next.
struct EarsLine {
    /// A word and when it began. A guess comes as one piece, without word times.
    struct Part { let text: String; let start: Double? }
    private var turn = EarsTurn(), next = EarsTurn()
    /// Seconds of sound so far, where the sentence being finished ends, up to
    /// where sentences were taken, and up to where words are final.
    private var sent = 0.0, until: Double?, taken = 0.0, settled = 0.0
    private var words = 0
    private let slip = 0.02
    var text: String { turn.text }
    /// Everything up to the end of the sentence has been written down.
    var ready: Bool { until.map { settled >= $0 - 0.05 } ?? false }

    mutating func wrote(_ parts: [Part], final: Bool, start: Double, end: Double, settled: Double) {
        if settled.isFinite { self.settled = max(self.settled, settled) }
        guard end > taken + slip else { return }
        // Where a word begins says which sentence it is in. Its end can be
        // stretched past the pause.
        let timed = final && parts.allSatisfy { $0.start != nil }
        func join(_ some: [Part]) -> String { some.map(\.text).joined() }
        var parts = parts
        if start < taken - slip {
            if timed { parts.removeAll { $0.start! < taken - slip } } else {
                parts = [Part(text: join(parts).split(separator: " ").dropFirst(words).joined(separator: " "), start: nil)]
            }
            if join(parts).isEmpty { return }
        }
        guard let until else { turn.wrote(join(parts), final: final); return }
        if start >= until - slip { next.wrote(join(parts), final: final); return }
        guard timed else { turn.wrote(join(parts), final: final); return }
        turn.wrote(join(parts.filter { $0.start! < until - slip }), final: final)
        let rest = parts.filter { $0.start! >= until - slip }
        if !rest.isEmpty { next.wrote(join(rest), final: final) }
    }
    /// The place where the sentence ends, once.
    mutating func heard(loud: Bool, seconds: Double) -> Double? {
        sent += seconds
        if until != nil { _ = next.heard(loud: loud, seconds: seconds); return nil }
        guard turn.heard(loud: loud, seconds: seconds) else { return nil }
        until = sent
        next = EarsTurn()
        return sent
    }
    mutating func take() -> String {
        let text = turn.take()
        taken = until ?? sent
        words = text.split(separator: " ").count
        until = nil
        next.reopen()
        turn = next
        next = EarsTurn()
        return text
    }
}
