import SwiftUI

struct Suggestion: Identifiable {
    let words: String
    var id: String { words }
    static let all = ["Text Sam that I’m ten minutes late", "Find a coffee shop open near me", "Play a cooking video on YouTube", "Remind me to call Mom at six"].map(Suggestion.init)
}

/// A question somebody has, answered in a few lines or steps.
struct Topic: Identifiable {
    let question: LocalizedStringKey
    let title: String
    let id: String
    var words = ""
    var steps = [String]()
    /// Choices rather than steps.
    var ways = [(icon: String, title: LocalizedStringKey, note: LocalizedStringKey)]()
    var note = ""

    static let talk = [
        Topic(question: "How do I answer a question?", title: "Answering Mobile Dive", id: "answer", words: "Any of these works, from any app:",
            ways: [("mic", "Say it", "Mobile Dive is still listening."), ("bell", "Tap its notification", "Reply or allow a step right there."),
                   ("keyboard", "Type in Mobile Dive", "The call goes on while you’re here.")]),
        Topic(question: "What does Claude see?", title: "What Claude gets", id: "privacy",
            words: "Pictures of your whole screen and your words as text, only during a call. That includes notifications and every app you open. This iPhone turns your voice into text by itself.",
            note: "Keep private things off screen, or stop the call first. With OpenRouter, it and the model’s maker get the same. With Skydive, OpenAI gets your screen and your voice."),
    ]
    static let setup = [
        Topic(question: "Where is Developer Mode?", title: "Approve Mobile Dive", id: "approve", words: "In Mobile Dive, tap Pair this iPhone. Then:", steps: Pairing.steps),
        Topic(question: "Can I keep my VPN on?", title: "Your own VPN", id: "vpn",
            words: "iOS runs one VPN at a time, so a call pauses yours. Turn it back on afterward if it stays off.",
            note: "Clash, sing-box and Surge can share theirs instead. Fix a problem has the setting."),
        Topic(question: "Does it work on cellular?", title: "Starting on cellular", id: "cellular",
            words: "Yes, once a call has started. iOS only opens its controls on Wi-Fi or offline, so when Mobile Dive asks:",
            steps: ["Turn on **Airplane Mode**.", "Wait for Mobile Dive to connect.", "Turn it **off** again."]),
        Topic(question: "What do I need for Claude?", title: "Claude API key", id: "plan",
            words: "An API key from the Claude Console. You pay for what you use. Claude Max includes API credits, which you link on claude.ai under Settings, Billing.",
            note: "Your Claude login doesn’t work here, only an API key. OpenRouter uses its own credit, and Skydive needs ChatGPT Pro or Business Premium."),
        Topic(question: "What gets downloaded?", title: "Downloads", id: "download",
            words: "Up to three things, once each: Apple’s control files (20.5 MB) if your iPhone needs them, Apple’s speech recognition for your language, and the voice for spoken replies (28 MB) if you turn that on."),
    ]
}

struct TopicPage: View {
    let topic: Topic
    var body: some View {
        ChoicePage(title: "") {
            FlightTitle(title: topic.title, words: topic.words)
            if !topic.steps.isEmpty { FlightSteps(steps: topic.steps) }
            if topic.id == "approve" { Pairing.Help() }
            if !topic.ways.isEmpty {
                FlightSection {
                    ForEach(topic.ways, id: \.icon) { FlightRow(title: $0.title, note: $0.note, icon: $0.icon) }
                }
            }
            if !topic.note.isEmpty { Text(topic.note).foregroundStyle(FlightPalette.detail).lineSpacing(3) }
        }
    }
}

/// Each way to start a call without opening the app.
enum StartWay: String, CaseIterable, Identifiable {
    case action, control, siri
    var id: Self { self }
    var name: LocalizedStringKey {
        switch self {
        case .action: "Action button"
        case .control: "Control Center"
        case .siri: "Siri"
        }
    }
    var icon: String {
        switch self {
        case .action: "button.programmable"
        case .control: "switch.2"
        case .siri: "waveform"
        }
    }
    var title: String {
        switch self {
        case .action: "Start with the Action button"
        case .control: "Start from Control Center"
        case .siri: "Start with Siri"
        }
    }
    var steps: [String] {
        switch self {
        case .action: ["Open **Settings › Action Button**.", "Swipe to **Controls**.", "Choose **Mobile Dive**."]
        case .control: ["Open Control Center and tap **+**.", "Tap **Add a Control**.", "Choose **Mobile Dive**."]
        case .siri: ["Say **“Hey Siri, start Mobile Dive.”**", "Choose **Share Entire Screen**.", "Start talking."]
        }
    }
    var note: String {
        switch self {
        case .action: "Then press it in any app to start a call, and again to end it."
        case .control: "Then tap it in any app to start a call, and again to end it."
        case .siri: "Nothing to set up. It works in any app."
        }
    }
}
struct StartWayPage: View {
    let way: StartWay
    var body: some View {
        ChoicePage(title: "") {
            Image(systemName: way.icon).font(.system(size: 34, weight: .regular)).frame(height: 44).accessibilityHidden(true)
            FlightTitle(title: way.title)
            FlightSteps(steps: way.steps)
            Text(way.note).foregroundStyle(FlightPalette.detail).lineSpacing(3)
        }
    }
}

struct HelpPage: View {
    let close: () -> Void
    var body: some View {
        FlightPage(title: "How it works", large: true, close: close) {
            FlightSteps(steps: [
                "**Start.** Tap Start talking, turn on Microphone and choose Share Entire Screen.",
                "**Talk.** Say what you need. Claude taps and types while you watch.",
                "**Stop.** Tap the sharing indicator at the top of the screen, or come back here.",
            ])
            FlightSection(title: "Try saying", inset: 18) {
                ForEach(Suggestion.all) { FlightRow(title: "“\($0.words)”") }
            }
            topics("During a call", Topic.talk)
            topics("Setup", Topic.setup)
            FlightSection(footer: "Every problem shows a code, such as MD-31. Look it up here.", inset: 18) {
                NavigationLink { GuideList() } label: { FlightRow(title: "Fix a problem") { RowArrow() } }.buttonStyle(RowButton()).accessibilityIdentifier("help.guide")
            }
        }
    }
    private func topics(_ title: LocalizedStringKey, _ list: [Topic]) -> some View {
        FlightSection(title: title, inset: 18) {
            ForEach(list) { topic in
                NavigationLink { TopicPage(topic: topic) } label: { FlightRow(title: topic.question) { RowArrow() } }
                    .buttonStyle(RowButton()).accessibilityIdentifier("help." + topic.id)
            }
        }
    }
}
