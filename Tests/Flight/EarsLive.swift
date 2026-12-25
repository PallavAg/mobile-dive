// Real sound through Apple's recognizer, on this Mac.
import Foundation

/// Plays a 16 kHz recording at the speed of speech, the way a call does.
@main enum EarsLive {
    static func main() async throws {
        let sound = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])).dropFirst(44)
        let ears = RouterEars()
        let start = ContinuousClock.now
        func now() -> Double { (ContinuousClock.now - start) / .seconds(1) }
        try await ears.open()
        print(String(format: "ready after %.2fs", now()))
        let feed = Task {
            var rest = sound[...]
            while !Task.isCancelled {
                // Silence after the recording, as from a real microphone.
                let part = rest.count >= 1600 ? Data(rest.prefix(1600)) : Data(count: 1600)
                rest = rest.dropFirst(1600)
                if rest.isEmpty, !part.contains(where: { $0 != 0 }) == false { print(String(format: "sound over at %.2fs", now())) }
                ears.send(part)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        Task { try? await Task.sleep(for: .seconds(Double(sound.count) / 32_000 + 6)); ears.close() }
        var sentences = [String]()
        while let words = try await ears.next() {
            if words.final { sentences.append(words.text); print(String(format: "%.2fs  %@", now(), words.text)) }
        }
        feed.cancel()
        let all = sentences.joined(separator: " ").lowercased()
        guard sentences.count == 2, all.contains("dark mode"), all.contains("timer") else { print("FAILED: \(sentences)"); exit(1) }
        print("Passed two spoken sentences")
    }
}
