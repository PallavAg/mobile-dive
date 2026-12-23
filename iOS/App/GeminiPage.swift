import SwiftUI
import UIKit

/// The third way in: Gemini Live, with a key its owner made at Google.
struct GeminiPage: View {
    /// Says what was wrong with the key, or nothing once it is saved.
    let paste: (String) async -> String?
    let close: () -> Void
    @State private var trouble: String?
    @State private var checking = false

    var body: some View {
        FlightPage(title: "Gemini", id: "gemini.done", close: close) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Use Gemini Live").font(.title.weight(.bold)).tracking(-0.8).accessibilityAddTraits(.isHeader)
                Text("With your own Gemini API key. A Google AI subscription isn’t one. Experimental.")
                    .foregroundStyle(FlightPalette.detail).lineSpacing(3)
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
            FlightSection {
                FlightRow(title: "What is shared", note: "Google hears you and sees your entire screen, notifications too", icon: "eye.fill", hue: .lilac)
                FlightRow(title: "What it costs", note: "Google bills your key. With an unpaid key, it may use your calls to improve its products", icon: "creditcard.fill", hue: .mint)
            }
        } bottom: {
            VStack(spacing: 6) {
                if let trouble {
                    Text(trouble).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(.bottom, 4)
                        .accessibilityIdentifier("gemini.trouble")
                }
                Button(checking ? "Checking…" : "Paste your key", action: add).buttonStyle(FlightButton()).disabled(checking)
                    .accessibilityIdentifier("gemini.paste")
                Link("Get a key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/api-keys")!)
                    .buttonStyle(FlightTextButton())
            }
            .frame(maxWidth: 370).frame(maxWidth: .infinity).padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 6)
        }
    }
    private func add() {
        guard let key = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              (20...256).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            trouble = "Copy a key from Google AI Studio first."
            return
        }
        checking = true
        trouble = nil
        Task {
            trouble = await paste(key)
            checking = false
        }
    }
}
