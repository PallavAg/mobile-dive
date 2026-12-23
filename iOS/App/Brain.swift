import Foundation

/// Who runs the phone.
enum Brain: String, CaseIterable, Sendable {
    /// Skydive is one OpenAI model that listens, watches and acts. `mix` is a
    /// speech service and a vision model of the owner's choice, both paid from
    /// their OpenRouter account. `gemini` is Google's live model, with the
    /// owner's own API key.
    case skydive, mix, gemini
    private static let slot = "brain"
    static var chosen: Self {
        get { UserDefaults.standard.string(forKey: slot).flatMap(Self.init) ?? .skydive }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: slot) }
    }
    var routed: Bool { self == .mix }
    /// What the app calls it in a sentence or on a button.
    var name: String { self == .gemini ? "Gemini" : routed ? "Mobile Dive" : "Skydive" }
    var account: String { self == .gemini ? "Gemini" : routed ? "OpenRouter" : "ChatGPT" }
    /// Who answers a call, and whose servers those are.
    var service: String { self == .gemini ? "Gemini" : routed ? "OpenRouter" : "Skydive" }
    var company: String { self == .gemini ? "Google" : routed ? "OpenRouter" : "OpenAI" }
}
