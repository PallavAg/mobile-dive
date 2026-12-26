import SwiftUI

/// The two other ways to run a call, for whoever asks. ChatGPT stays the first
/// choice, so the comparison starts with it.
struct MoreOptions: View {
    /// The AI on this iPhone was picked and is getting ready.
    let local: () -> Void
    let connect: () -> Void
    let paste: (String) async -> String?
    let close: () -> Void
    private let mind = PhoneMind.shared

    var body: some View {
        FlightPage(title: "More options", id: "options.done", close: close) {
            FlightSection {
                NavigationLink { LocalOffer(start: local) } label: {
                    FlightRow(title: "Local", note: mind.present ? "Runs on this iPhone. Free and private." : "Needs an iPhone with 8 GB of memory.", icon: "iphone") {
                        if mind.present { RowArrow() }
                    }
                }
                .buttonStyle(RowButton()).disabled(!mind.present).accessibilityIdentifier("options.local")
                NavigationLink {
                    ChoicePage(title: "OpenRouter") { RouterWords() } bottom: { RouterButtons(connect: connect, paste: paste) }
                } label: {
                    FlightRow(title: "OpenRouter", note: "Runs a model you choose. Pay as you go.", icon: "slider.horizontal.3") { RowArrow() }
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("options.router")
            }
            Comparison()
        }
    }
}

/// What to know before the download, and the button that starts it.
private struct LocalOffer: View {
    let start: () -> Void
    private let mind = PhoneMind.shared
    var body: some View {
        ChoicePage(title: "Local") {
            FlightTitle(title: "An AI that stays on your iPhone", words: "Free, without an account. Experimental.")
            FlightSection {
                FlightRow(title: "Good at", note: "Short requests that name what’s on screen, like “Go to Night Shift.”", icon: "checkmark")
                FlightRow(title: "Not so good at", note: "Bigger tasks. It’s slower and can lose its way.", icon: "tortoise")
                FlightRow(title: "To get it", note: "Download \(PhoneMind.size) GB, best on Wi-Fi. Then about \(PhoneMind.minutes) minutes of setup, once.", icon: "arrow.down")
                FlightRow(title: "What is shared", note: "Nothing. Your screen and voice stay here.", icon: "lock")
            }
        } bottom: {
            Button(mind.state == .ready ? "Use it" : PhoneMind.here ? "Set up" : "Download") {
                if mind.state != .ready { mind.prepare() }
                start()
            }
            .buttonStyle(FlightButton()).accessibilityIdentifier("local.start")
            .frame(maxWidth: 480).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 8)
        }
    }
}

/// Side by side, in as few words as it takes.
private struct Comparison: View {
    private struct Way: Identifiable {
        let name: String, accuracy: Int, speed: Int, cost: String, sees: String, limit: String
        var id: String { name }
    }
    private static let ways = [
        Way(name: "ChatGPT", accuracy: 4, speed: 4, cost: "Part of your plan", sees: "OpenAI", limit: "Not in every plan or region"),
        Way(name: "Local", accuracy: 2, speed: 2, cost: "Free", sees: "No one", limit: "Gets lost in bigger tasks"),
        Way(name: "OpenRouter", accuracy: 3, speed: 3, cost: "About 7¢ a request", sees: "The model’s maker", limit: "Costs add up"),
    ]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        FlightSection(title: "How they compare", footer: "Local and OpenRouter are experimental.", inset: 18) {
            if type.isAccessibilitySize {
                // Columns would leave room for a few letters each.
                ForEach(Self.ways) { way in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(way.name).font(.headline)
                        ForEach(Self.facts, id: \.title) { fact in
                            VStack(alignment: .leading, spacing: 4) { label(fact.title); cell(fact, way) }
                        }
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                line { way in Text(way.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                    .accessibilityHidden(true)
                ForEach(Self.facts, id: \.title) { fact in
                    VStack(alignment: .leading, spacing: 7) {
                        label(fact.title).padding(.horizontal, 18).accessibilityHidden(true)
                        columns { way in cell(fact, way) }
                    }
                    .padding(.vertical, 13)
                }
            }
        }
    }
    private struct Fact {
        let title: String
        var bars: KeyPath<Way, Int>?
        var words: KeyPath<Way, String>?
    }
    private static let facts = [
        Fact(title: "Accuracy", bars: \.accuracy), Fact(title: "Speed", bars: \.speed), Fact(title: "Cost", words: \.cost),
        Fact(title: "Sees your screen", words: \.sees), Fact(title: "Limits", words: \.limit),
    ]
    private func label(_ words: String) -> some View { Text(words).font(.caption).foregroundStyle(FlightPalette.detail) }
    private func line(@ViewBuilder _ content: @escaping (Way) -> some View) -> some View { columns(content).padding(.vertical, 14) }
    private func columns(@ViewBuilder _ content: @escaping (Way) -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Self.ways) { way in content(way).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(.horizontal, 18)
    }
    @ViewBuilder private func cell(_ fact: Fact, _ way: Way) -> some View {
        if let bars = fact.bars {
            HStack(spacing: 3) {
                ForEach(1...4, id: \.self) { step in
                    Capsule().fill(step <= way[keyPath: bars] ? FlightPalette.ink : FlightPalette.line).frame(width: 15, height: 5)
                }
            }
            .frame(minHeight: 14)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(way.name), \(fact.title): \(way[keyPath: bars]) of 4")
        } else if let words = fact.words {
            Text(way[keyPath: words]).font(.footnote).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\(way.name), \(fact.title): \(way[keyPath: words])")
        }
    }
}
