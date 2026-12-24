import Foundation

/// Who runs the phone.
enum Brain: String, CaseIterable, Sendable {
    /// Skydive is one OpenAI model that listens, watches and acts. `mix` is a
    /// speech service and a vision model of the owner's choice, both paid from
    /// their OpenRouter account. CPA uses local speech and a custom vision endpoint.
    case skydive, mix, cpa
    private static let slot = "brain"
    static var chosen: Self {
        get { UserDefaults.standard.string(forKey: slot).flatMap(Self.init) ?? .skydive }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: slot) }
    }
    var routed: Bool { self != .skydive }
    /// What the app calls it in a sentence or on a button.
    var name: String { routed ? "Mobile Dive" : "Skydive" }
    var account: String { self == .cpa ? "CLIProxyAPI" : routed ? "OpenRouter" : "ChatGPT" }
}
