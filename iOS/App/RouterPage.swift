import SwiftUI

/// Connecting one AI later on, over whatever is open.
struct RouterPage: View {
    let brain: Brain
    let paste: (String) async -> String?
    let signIn: () -> Void
    let close: () -> Void

    var body: some View {
        FlightPage(title: "\(brain.title)", id: "router.done", close: close) {
            AIIcon(brain: brain, size: 72)
            FlightTitle(title: ConnectFacts.title(brain), words: ConnectFacts.words(brain))
            ConnectFacts(brain: brain)
        } bottom: {
            ConnectButtons(brain: brain, paste: paste, signIn: signIn, other: close)
                .frame(maxWidth: 480).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
        }
    }
}
