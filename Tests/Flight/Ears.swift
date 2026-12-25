// Checks for when a sentence is over.
import Foundation

/// Fifty milliseconds of sound at a time, loud or quiet, and words as they come.
@main enum EarsChecks {
    static func main() {
        func check(_ ok: Bool, _ what: String) { if !ok { fatalError("FAILED: " + what) } }
        /// Seconds until the sentence ends, or nil if it doesn't.
        func ends(_ turn: inout EarsTurn, loud: Bool, within seconds: Double) -> Double? {
            for step in 1...Int(seconds * 20) where turn.heard(loud: loud, seconds: 0.05) { return Double(step) * 0.05 }
            return nil
        }
        var turn = EarsTurn()
        check(ends(&turn, loud: false, within: 5) == nil, "silence says nothing")
        check(ends(&turn, loud: true, within: 5) == nil, "noise without words says nothing")
        turn.wrote("Open Settings", final: false)
        check(ends(&turn, loud: true, within: 0.5) == nil, "still talking")
        let quiet = ends(&turn, loud: false, within: 2)
        check(quiet != nil && (0.75...0.9).contains(quiet!), "most of a second after the voice stops")
        check(ends(&turn, loud: false, within: 2) == nil, "a sentence ends once")
        // Its last words arrive while it is being finished.
        turn.wrote("Open Settings.", final: true)
        check(turn.take() == "Open Settings." && turn.text.isEmpty, "the finished sentence")

        // The recognizer settles long sentences piece by piece.
        turn.wrote("Open Settings", final: true)
        turn.wrote(" and turn", final: false)
        turn.wrote(" and turn on dark mode", final: false)
        check(turn.text == "Open Settings and turn on dark mode", "pieces join, guesses are replaced")
        check(turn.take() == "Open Settings and turn on dark mode", "a guess counts if nothing better comes")

        // A short pause inside a sentence isn't its end.
        turn.wrote("Open", final: false)
        check(ends(&turn, loud: true, within: 0.2) == nil && ends(&turn, loud: false, within: 0.3) == nil && ends(&turn, loud: true, within: 0.2) == nil && ends(&turn, loud: false, within: 0.3) == nil, "a breath")
        // So is stopping to think.
        turn.wrote("Open Settings and", final: false)
        check(ends(&turn, loud: true, within: 0.2) == nil && ends(&turn, loud: false, within: 0.7) == nil, "a pause to think")
        // Words that are still coming keep it open, however quiet the voice.
        turn.wrote("Open the", final: false)
        check(ends(&turn, loud: false, within: 0.25) == nil, "new words")
        _ = turn.take()

        // Music never goes quiet, so words that stop coming end the sentence.
        turn.wrote("Pause the music", final: false)
        let steady = ends(&turn, loud: true, within: 4)
        check(steady != nil && (1.2...2).contains(steady!), "over music")
        turn.wrote("Pause the music", final: false)
        _ = turn.take()
        check(ends(&turn, loud: false, within: 3) == nil, "nothing left over")
        turn.wrote(",... Set a timer.", final: true)
        check(turn.take() == "Set a timer.", "nothing in front of it")

        // Sentences on one line of sound: each word is heard once, in the right one.
        func part(_ text: String, _ start: Double) -> EarsLine.Part { .init(text: text, start: start) }
        func speak(_ line: inout EarsLine) { for _ in 0..<20 { _ = line.heard(loud: true, seconds: 0.05) } }
        func pause(_ line: inout EarsLine, _ name: String) -> Double {
            for _ in 0..<40 { if let until = line.heard(loud: false, seconds: 0.05) { return until } }
            fatalError("FAILED: no end, \(name)")
        }
        var line = EarsLine()
        speak(&line); speak(&line)
        line.wrote([part("Message", 0), part(" Anna", 0.6)], final: true, start: 0, end: 1.2, settled: 1.2)
        let first = pause(&line, "first")
        // "saying I'm late" was spoken but isn't written yet.
        check(!line.ready, "waits for sound that isn't written yet")
        // The recognizer stretches the last word past the pause, as it really does.
        line.wrote([part(" saying", 1.2), part(" I'm", 1.5), part(" late", 1.8)], final: true, start: 1.2, end: first + 0.05, settled: first + 0.05)
        check(line.ready && line.take() == "Message Anna saying I'm late", "its last words")
        check(line.text.isEmpty, "a stretched word isn't heard again")

        // The owner goes on while the sentence is being finished.
        speak(&line)
        let open = first + 0.1
        line.wrote([part("Open Maps", open)], final: false, start: open, end: first + 0.9, settled: first)
        let second = pause(&line, "second")
        line.wrote([part("Open Maps.", open)], final: false, start: open, end: second + 0.05, settled: first)
        check(line.text == "Open Maps.", "a late guess stays in its own sentence")
        speak(&line)
        line.wrote([part("and zoom", second + 0.1)], final: false, start: second + 0.1, end: second + 0.8, settled: first)
        check(line.text == "Open Maps.", "new words don't join the old sentence")
        line.wrote([part("Open", open), part(" Maps.", open + 0.4)], final: true, start: open, end: second, settled: second)
        check(line.ready && line.take() == "Open Maps." && line.text == "and zoom", "they start the next one")

        // A late result can cover both. Only what is new counts.
        line.wrote([part("Open", open), part(" Maps.", open + 0.4), part(" And", second + 0.1), part(" zoom", second + 0.4), part(" in.", second + 0.7)], final: true, start: open, end: second + 0.9, settled: second + 0.9)
        check(line.text == " And zoom in.", "nothing twice, by time")
        let third = pause(&line, "third")
        check(line.take() == "And zoom in.", "third")
        line.wrote([part("And zoom in. Now stop", second + 0.2)], final: false, start: second + 0.2, end: third + 1, settled: 0)
        check(line.text == "Now stop", "nothing twice, by count, as guesses have no word times")
        line.wrote([part("Old", 0.5)], final: true, start: 0, end: 0.5, settled: 0.5)
        check(line.text == "Now stop", "old results are dropped")
        print("Passed ends of sentences")
    }
}
