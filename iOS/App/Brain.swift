import Foundation

/// Where a model is asked, one step at a time. Each has a key of its own.
enum RouterService: String, Codable, CaseIterable, Sendable {
    case claude, openRouter
    var name: String { self == .claude ? "Claude" : "OpenRouter" }
}

/// Who runs the phone.
enum Brain: String, CaseIterable, Sendable, Identifiable {
    /// Skydive is one OpenAI model that listens, watches and acts. `mix` is
    /// Apple's speech recognition on this iPhone and Claude, paid from the
    /// owner's own API account. `router` is the same with a model from OpenRouter.
    case mix, skydive, router
    private static let slot = "brain"
    static var chosen: Self {
        get { UserDefaults.standard.string(forKey: slot).flatMap(Self.init) ?? .mix }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: slot) }
    }
    var id: Self { self }
    /// Nil for Skydive, which has a connection of its own.
    var service: RouterService? { self == .mix ? .claude : self == .router ? .openRouter : nil }
    var routed: Bool { service != nil }
    /// What the app calls it in a sentence or on a button.
    var name: String { routed ? "Mobile Dive" : "Skydive" }
    var account: String { service?.name ?? "ChatGPT" }
    /// Under its icon.
    var title: String { service?.name ?? "Skydive" }
}
