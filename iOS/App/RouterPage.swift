import SwiftUI
import UIKit

/// Models its owner picks, paid for through OpenRouter.
struct RouterPage: View {
    let connect: () -> Void
    /// Says what was wrong with the key, or nothing once it is saved.
    let paste: (String) async -> String?
    let close: () -> Void
    var body: some View {
        FlightPage(title: "OpenRouter", id: "router.done", close: close) { RouterWords() } bottom: { RouterButtons(connect: connect, paste: paste) }
    }
}
struct RouterWords: View {
    var body: some View {
        FlightTitle(title: "Pick your own models", words: "No ChatGPT plan needed. Experimental.")
        FlightSection {
            FlightRow(title: "Pay as you go", note: "About 7¢ a request or 22¢ an hour. $1 is enough to start.", icon: "creditcard")
            FlightRow(title: "What is shared", note: "ElevenLabs hears you. Your model sees the screen.", icon: "eye")
        }
    }
}
struct RouterButtons: View {
    let connect: () -> Void
    let paste: (String) async -> String?
    @State private var trouble: String?
    @State private var checking = false
    /// What was on the clipboard, until its owner has seen it and said yes.
    @State private var found: String?
    var body: some View {
        VStack(spacing: 6) {
            if let trouble {
                Text(trouble).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(.bottom, 4)
                    .accessibilityIdentifier("router.trouble")
            }
            Button("Connect OpenRouter", action: connect).buttonStyle(FlightButton()).accessibilityIdentifier("router.connect")
            Button(checking ? "Checking…" : "Paste a key instead", action: add).buttonStyle(FlightTextButton()).disabled(checking)
                .accessibilityIdentifier("router.paste")
        }
        .frame(maxWidth: 480).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
        .alert("Is this your key?", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { key in
            Button("Use this key") { save(key) }
            Button("Cancel", role: .cancel) {}
        } message: { key in
            Text(verbatim: "\(RouterCatalog.ends(key))\n\nOther apps and websites can change what you copied. Only continue if this matches your key. Your calls will use its account, and it replaces any saved key.")
        }
    }
    /// Any app or website can write the clipboard, so nothing is saved from here.
    private func add() {
        guard let key = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), key.hasPrefix("sk-or-") else {
            trouble = "Copy a key from openrouter.ai first. It starts with sk-or-."
            return
        }
        trouble = nil
        found = key
    }
    private func save(_ key: String) {
        checking = true
        Task {
            trouble = await paste(key)
            checking = false
        }
    }
}
