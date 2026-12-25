import SwiftUI

/// Any model by name, and the settings sent with it. Everything left alone
/// stays the way we tested it.
struct AdvancedPage: View {
    @Binding var setup: RouterSetup

    var body: some View {
        ChoicePage(title: "Advanced") {
            OwnModel(setup: $setup)
            FlightSection(title: "Settings", inset: 18) {
                Option(title: "Thinking", choice: $setup.tuning.thinking, choices: [
                    (.low, "Low"), (.medium, "Medium"), (.high, "High")])
                Option(title: "Picture size", choice: $setup.tuning.side, choices: [(768, "Small"), (1024, "Medium"), (1536, "Large")])
                Option(title: "Tap positions", choice: $setup.tuning.pixels, choices: [(true, "Pixels"), (false, "Thousandths")])
            }
            FlightSection(title: "Timing", inset: 18) {
                Switch(title: "Start before I finish", note: "Opens apps as you name them", on: $setup.eager)
                Switch(title: "Instant commands", note: "Such as “Open Maps”, in English", on: $setup.instant)
            }
            FlightSection(title: "Extra instructions") {
                Words(text: $setup.tuning.words.words, prompt: "Always use metric units.", id: "ai.words")
            }
            FlightSection(title: "Request JSON", footer: trouble) {
                Words(text: $setup.tuning.json.words, prompt: #"{"max_tokens": 8000}"#, code: true, id: "ai.json")
            }
            if setup.changes > 0 {
                Button("Reset settings") {
                    withAnimation { setup.tuning = .init(); setup.eager = true; setup.instant = true }
                }
                .buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("ai.reset")
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
    private var trouble: LocalizedStringKey? {
        let json = setup.tuning.json?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return json.isEmpty || RouterTuning.object(json) != nil ? nil : "Not valid JSON yet, so it’s left out."
    }
}

private extension Optional where Wrapped == String {
    /// A text field needs words, and none of them means nothing was set.
    var words: String {
        get { self ?? "" }
        set { self = newValue.isEmpty ? nil : newValue }
    }
}

private struct OwnModel: View {
    @Binding var setup: RouterSetup
    @State private var name = ""
    @State private var state = Note.none
    @State private var work: Task<Void, Never>?
    @FocusState private var writing: Bool
    private enum Note: Equatable { case none, testing, finding, said(LocalizedStringKey, good: Bool) }
    private var service: RouterService { setup.hands.service }
    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var fresh: Bool { !typed.isEmpty && typed != setup.hands.id }

    var body: some View {
        FlightSection(title: "Model", footer: service == .claude ? "A Claude model by its API name. It has to see pictures and use tools." : "A model by its full name on OpenRouter. It has to see pictures and use tools.", inset: 18) {
            HStack(spacing: 10) {
                TextField(service == .claude ? "claude-…" : "maker/model", text: $name).font(.body.monospaced()).focused($writing)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).submitLabel(.done)
                    .onSubmit { if fresh { take() } }
                    .accessibilityLabel("Model name").accessibilityIdentifier("ai.model")
                if fresh {
                    Button("Use", action: take).font(.body.weight(.semibold)).foregroundStyle(FlightPalette.ink)
                       .accessibilityIdentifier("ai.model.use")
                }
            }
            .padding(.horizontal, 18).frame(minHeight: 58)
            HStack(spacing: 10) {
                note.font(.subheadline).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if state == .testing || state == .finding { ProgressView() }
                else if !fresh { action("Test", test).accessibilityIdentifier("ai.model.test") }
            }
            .padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 58)
        }
        .onAppear { name = setup.hands.id }
        .onDisappear { work?.cancel() }
        .onChange(of: name) { state = .none }
    }
    private func action(_ title: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run).font(.body.weight(.semibold)).foregroundStyle(FlightPalette.ink).frame(minHeight: 44)
    }
    private var note: Text {
        switch state {
        case .finding: Text("Looking it up…").foregroundStyle(FlightPalette.detail)
        case .testing: Text("Asking for one tap…").foregroundStyle(FlightPalette.detail)
        case .said(let words, let good): Text(words).foregroundStyle(good ? FlightPalette.good : FlightPalette.ink)
        case .none: Text(fresh ? "Not in use yet" : "In use: \(setup.hands.name)").foregroundStyle(FlightPalette.detail)
        }
    }
    private func take() {
        writing = false
        let id = typed
        if let known = RouterModel.tested(service).first(where: { $0.id == id }) { keep(known); return }
        if service == .claude {
            guard id.hasPrefix("claude-"), !id.contains("/") else { state = .said("Only Claude models work here. Their names start with claude-.", good: false); return }
            keep(.named(id))
            return
        }
        guard id.contains("/") else { state = .said("Write the maker too, as in openai/gpt-6.1-terra.", good: false); return }
        state = .finding
        work = Task {
            // The list knows how a model likes to be asked.
            let list = try? await RouterCatalog.models()
            guard !Task.isCancelled, state == .finding else { return }
            keep(list.flatMap { RouterCatalog.find(id, in: $0) } ?? .named(id))
        }
    }
    private func keep(_ model: RouterModel) {
        setup.hands = model
        name = model.id
        state = .none
    }
    private func test() {
        writing = false
        state = .testing
        work = Task {
            let outcome = await RouterProbe.run(setup)
            guard !Task.isCancelled else { return }
            switch outcome {
            case .hit(let seconds): state = .said("Hit the target in \(ModelPrice.seconds(seconds)).", good: true)
            case .turned(let pixels):
                setup.tuning.pixels = pixels
                state = .said("Hit the target counting in \(pixels ? "pixels" : "thousandths"), so taps now do too.", good: true)
            case .missed: state = .said("Missed the target. It may not suit this.", good: false)
            case .failed(let why): state = .said("\(why)", good: false)
            }
        }
    }
}

/// A setting that is ours until its owner picks another.
private struct Option<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var choice: Value?
    let choices: [(value: Value, name: String)]
    var body: some View {
        HStack {
            Text(title).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
            Picker(title, selection: $choice) {
                Text("Automatic").tag(Value?.none)
                ForEach(choices, id: \.value) { Text($0.name).tag(Value?.some($0.value)) }
            }
            .labelsHidden().pickerStyle(.menu).tint(choice == nil ? FlightPalette.detail : FlightPalette.ink)
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(minHeight: 54)
    }
}

private struct Words: View {
    @Binding var text: String
    let prompt: String
    var code = false
    let id: String
    var body: some View {
        TextField(prompt, text: $text, axis: .vertical).lineLimit(2...8)
            .font(code ? .callout.monospaced() : .body)
            .textInputAutocapitalization(code ? .never : .sentences).autocorrectionDisabled(code)
            .keyboardType(code ? .asciiCapable : .default)
            .padding(.horizontal, 18).padding(.vertical, 14).accessibilityIdentifier(id)
    }
}
