import SwiftUI

/// Who runs the phone, and the choices that change how. Everything applies from
/// the next call.
struct YourAIPage: View {
    let brain: Brain
    let links: Set<Brain>
    let use: (Brain) -> Void
    let connect: (Brain) -> Void

    var body: some View {
        ChoicePage(title: "Your AI") {
            FlightSection(footer: brain == .skydive ? "OpenAI hears you and sees your screen." : nil, inset: 76) {
                ForEach(Brain.allCases) { one in
                    AIRow(brain: one, state: one == brain && links.contains(one) ? .used : links.contains(one) ? .linked : .open) {
                        if links.contains(one) { use(one) } else { connect(one) }
                    }
                }
            }
            if let service = brain.service { MixSections(service: service).id(service) }
        }
    }
}
private struct AIRow: View {
    enum Status { case used, linked, open }
    let brain: Brain
    let state: Status
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                AIIcon(brain: brain, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(brain.title).font(.headline)
                    Text(state == .used ? "In use" : state == .linked ? "Connected" : "Not connected").font(.footnote).foregroundStyle(FlightPalette.detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if state == .used { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(FlightPalette.good).padding(.trailing, 6) }
                else {
                    Text(state == .linked ? "Use" : "Connect").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 36)
                        .background(FlightPalette.soft, in: Capsule())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(RowButton()).accessibilityElement(children: .combine)
        .accessibilityAddTraits(state == .used ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("ai." + brain.rawValue)
    }
}

private struct MixSections: View {
    let service: RouterService
    @State private var setup: RouterSetup
    @State private var last = RouterTally.last
    init(service: RouterService) {
        self.service = service
        _setup = State(initialValue: .saved(service))
    }

    var body: some View {
        FlightSection(footer: footer) { Tradeoff(setup: $setup).padding(18) }
        FlightSection {
            NavigationLink { HandsPage(hands: $setup.hands) } label: {
                FlightRow(title: "Sees and taps", icon: "hand.tap") { RowArrow(value: "\(setup.hands.name)") }
            }
            .buttonStyle(RowButton()).accessibilityIdentifier("ai.hands")
            NavigationLink { AdvancedPage(setup: $setup) } label: {
                FlightRow(title: "Advanced", icon: "slider.horizontal.3") { RowArrow(value: setup.changes == 0 ? nil : "\(setup.changes) changed") }
            }
            .buttonStyle(RowButton()).accessibilityIdentifier("ai.advanced")
        }
        FlightSection(footer: service == .claude ? "This iPhone hears you. Claude gets your words and sees your screen."
            : "This iPhone hears you. OpenRouter and the model’s maker get your words and see your screen.") {
            if let last {
                FlightRow(title: "Last call", note: "\(words(last))", icon: "clock")
            }
            UsageLink(service: service)
        }
        .onChange(of: setup) { _, next in next.save() }
    }
    private var footer: LocalizedStringKey? {
        if setup.hands.passed == nil { return "Not tested by us." }
        return setup.tuning.changes > 0 ? "Tested without your own settings." : nil
    }
    /// What the choices above did for its owner, in numbers only.
    private func words(_ tally: RouterTally) -> String {
        ["\(tally.requests) \(tally.requests == 1 ? "request" : "requests")", tally.each.map { ModelPrice.seconds($0) + " a step" }, ModelPrice.words(tally.dollars * 100)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// The three tested places between fast and careful, and what each one means.
private struct Tradeoff: View {
    @Binding var setup: RouterSetup
    private var place: Binding<Double> {
        Binding(get: { Double((setup.preset ?? .balanced).rawValue) }, set: { value in
            guard let preset = RouterSetup.Preset(rawValue: Int(value.rounded())), preset != setup.preset else { return }
            setup.hands = preset.model(setup.hands.service)
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold)).tracking(-0.4)
            VStack(spacing: 6) {
                Slider(value: place, in: 0...2, step: 1) { Text("Speed or accuracy") } minimumValueLabel: {
                    Image(systemName: "hare.fill")
                } maximumValueLabel: {
                    Image(systemName: "scope")
                }
                .tint(FlightPalette.ink).opacity(setup.preset == nil ? 0.45 : 1).accessibilityIdentifier("ai.tradeoff")
                .accessibilityValue(Text(title))
                HStack { Text("Faster"); Spacer(); Text("More accurate") }.font(.caption).foregroundStyle(FlightPalette.detail)
            }
            if setup.hands.passed != nil {
                HStack(alignment: .top, spacing: 10) {
                    Fact(value: setup.hands.pace.map(ModelPrice.seconds), label: "a step")
                    Fact(value: setup.hands.passed.map { "\($0) of \(RouterModel.trials)" }, label: "tests passed")
                    Fact(value: setup.hands.each.map(ModelPrice.words), label: "a request")
                }
            }
        }
    }
    private var title: LocalizedStringKey {
        switch setup.preset {
        case .fastest: "Fastest"
        case .balanced: "Balanced"
        case .careful: "Most careful"
        case nil: "Your own pick"
        }
    }
}
struct Fact: View {
    let value: String?
    let label: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(.headline).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(FlightPalette.detail).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
enum ModelPrice {
    static func words(_ cents: Double) -> String {
        cents < 1 ? "under 1¢" : cents < 100 ? "\(Int(cents.rounded()))¢" : (cents / 100).formatted(.currency(code: "USD"))
    }
    static func seconds(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(1)))) s" }
}
extension RouterModel {
    var each: Double? { cents.map { $0 / 10 } }
    var facts: String {
        [maker, pace.map(ModelPrice.seconds), passed.map { "\($0) of \(RouterModel.trials)" }, each.map(ModelPrice.words)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct HandsPage: View {
    @Binding var hands: RouterModel
    var body: some View {
        ChoicePage(title: "Sees and taps") {
            FlightSection(title: "Tested on an iPhone screen", footer: "Time a step, tests passed, cost a request.", inset: 18) {
                ForEach(RouterModel.tested(hands.service)) { model in row(model) }
            }
            if !RouterModel.tested(hands.service).contains(where: { $0.id == hands.id }) {
                FlightSection(title: "Your pick", footer: "Not tested by us.", inset: 18) { row(hands) }
            }
            if hands.service == .openRouter { ModelList(hands: $hands) }
        }
    }
    private func row(_ model: RouterModel) -> some View {
        Pick(title: "\(model.name)", note: "\(model.facts)", chosen: model.id == hands.id) { hands = model }
    }
}

/// Everything on OpenRouter that can see a screen and use tools.
struct ModelList: View {
    @Binding var hands: RouterModel
    @State private var all = [RouterModel]()
    @State private var query = ""
    @State private var failed = false
    private var found: [RouterModel] {
        query.isEmpty ? all : all.filter { ($0.maker + " " + $0.name + " " + $0.id).localizedStandardContains(query) }
    }
    var body: some View {
        FlightSection(title: "All models", footer: "They can see and tap. Prices are estimates, and only the tested ones were tried here.", inset: 18) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(FlightPalette.detail).accessibilityHidden(true)
                TextField("Find a model", text: $query).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("models.find")
            }
            .padding(.horizontal, 18).frame(minHeight: 54)
            if failed {
                Button { Task { await load() } } label: { FlightRow(title: "Couldn’t get the list", note: "Check your connection and tap to try again.") }.buttonStyle(RowButton())
            } else if all.isEmpty {
                ProgressView().frame(maxWidth: .infinity, minHeight: 54)
            }
            ForEach(found.prefix(60)) { one in Pick(title: "\(one.name)", note: "\(one.facts)", chosen: one.id == hands.id) { hands = one } }
        }
        .task { await load() }
    }
    private func load() async {
        failed = false
        all = (try? await RouterCatalog.models()) ?? []
        failed = all.isEmpty && !Task.isCancelled
    }
}

private struct Pick: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let chosen: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body)
                    Text(note).font(.footnote).foregroundStyle(FlightPalette.detail)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if chosen { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
            }
            .padding(.horizontal, 18).padding(.vertical, 13).contentShape(Rectangle())
        }
        .buttonStyle(RowButton()).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
