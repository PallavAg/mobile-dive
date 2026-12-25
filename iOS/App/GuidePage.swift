// The guide and what happens to your data, inside the app.
import SwiftUI

/// Every section, the ones without a code first.
struct GuideList: View {
    private var chapters: [String] {
        GuideText.all.reduce(into: [String]()) { if $1.code != nil, !$0.contains($1.chapter) { $0.append($1.chapter) } }
    }
    var body: some View {
        ChoicePage(title: "Fix a problem") {
            FlightSection(inset: 18) { ForEach(GuideText.all.filter { $0.code == nil }) { row($0) } }
            ForEach(chapters, id: \.self) { chapter in
                FlightSection(title: "\(chapter)", inset: 18) { ForEach(GuideText.all.filter { $0.code != nil && $0.chapter == chapter }) { row($0) } }
            }
        }
    }
    private func row(_ text: GuideText) -> some View {
        NavigationLink { GuideTopic(text: text) } label: {
            FlightRow(title: "\(text.title)") { RowArrow(value: text.code.map { "\($0)" }) }
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("guide." + text.id)
    }
}

struct GuideTopic: View {
    let text: GuideText
    var body: some View {
        ChoicePage(title: "\(text.code ?? "")") {
            FlightTitle(title: text.title)
            ForEach(Array(text.pieces.enumerated()), id: \.offset) { _, piece in
                switch piece {
                case .words(let words): line(words).foregroundStyle(FlightPalette.detail)
                case .steps(let steps): FlightSteps(steps: steps)
                case .points(let points): VStack(alignment: .leading, spacing: 14) { ForEach(points, id: \.self) { line($0) } }
                }
            }
        }
    }
    private func line(_ words: String) -> some View {
        Text(FlightSteps.styled(words)).lineSpacing(3).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Who gets what. It has to stay true to what the code does.
struct PrivacyPage: View {
    var body: some View {
        ChoicePage(title: "Privacy") {
            FlightTitle(title: "What leaves this iPhone", words: "Your screen and your words go to the AI you chose, only during a call you started.")
            FlightSection(title: "During a call") {
                FlightRow(title: "Claude", note: "Anthropic gets pictures of your whole screen and your words as text. Nobody is in between.", icon: "sparkles")
                FlightRow(title: "OpenRouter", note: "It and the model’s maker get the same. It is asked to use only services that don’t keep your data.", icon: "arrow.triangle.branch")
                FlightRow(title: "Skydive", note: "OpenAI gets your voice, your replies and your whole screen.", icon: "cloud")
            }
            FlightSection(title: "Before you share", footer: "Pictures include notifications and every app you open. Stop the call before you look at something private.") {
                FlightRow(title: "Your voice", note: "With Claude and OpenRouter, Apple’s speech recognition turns it into text on this iPhone.", icon: "waveform")
                FlightRow(title: "Notifications", note: "Answers can show on your Lock Screen. Change that in iPhone Settings, Notifications.", icon: "bell")
            }
            FlightSection(title: "Kept on this iPhone") {
                FlightRow(title: "Keys and pairing", note: "In the Keychain. Each key goes only to its own service.", icon: "key")
                FlightRow(title: "Reports", note: "Steps, counts and timing. Never sound, pictures or what you typed. Nothing is sent unless you share one.", icon: "doc.text")
            }
            FlightSection(title: "Downloads", footer: "Sign out under Settings removes the key of the AI in use. Remove pairing is under Settings, Connection.") {
                FlightRow(title: "Apple’s control files", note: "From GitHub or jsDelivr, during setup. Apple gets device identifiers to approve them.", icon: "arrow.down")
                FlightRow(title: "Speech and voice", note: "Speech recognition comes from Apple. The voice for spoken replies comes from Hugging Face, if you turn them on.", icon: "speaker.wave.2")
            }
        }
    }
}
