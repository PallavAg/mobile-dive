// Choosing and connecting an AI comes before pairing.
import SwiftUI
import UIKit

enum IntroStep { case welcome, connect, connected, model }

/// The app icon of an AI. Decoration: its name is always beside it.
struct AIIcon: View {
    let brain: Brain
    var size: CGFloat = 54
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        Image(brain == .mix ? "ai-claude" : brain == .skydive ? "ai-skydive" : "ai-openrouter").resizable().scaledToFit()
            .frame(width: size, height: size).clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.1), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}
private struct ConnectedMark: View {
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            .frame(width: 23, height: 23).background(FlightPalette.good, in: Circle())
            .overlay { Circle().stroke(FlightPalette.ground, lineWidth: 2) }
            .offset(x: 8, y: -8).accessibilityHidden(true)
    }
}

/// What connecting each AI means: what it costs and who gets what.
struct ConnectFacts: View {
    let brain: Brain
    static func title(_ brain: Brain) -> String { "Connect \(brain.title)" }
    static func words(_ brain: Brain) -> String {
        switch brain {
        case .mix: "Create an API key in the Claude Console, copy it, and paste it here."
        case .skydive: "Sign in with your ChatGPT account. No API key needed."
        case .router: "One account for models from many makers."
        }
    }
    var body: some View {
        FlightSection {
            switch brain {
            case .mix:
                FlightRow(title: "Pay as you go", note: "Claude Max includes API credits. Link them on claude.ai under Settings, Billing.", icon: "creditcard")
                FlightRow(title: "What Claude gets", note: "Your words as text and pictures of your screen. Your voice stays on this iPhone.", icon: "eye")
                FlightRow(title: "Where the key lives", note: "In this iPhone’s Keychain. It goes only to Anthropic.", icon: "lock")
            case .skydive:
                FlightRow(title: "Your plan", note: "Comes with ChatGPT Pro and Business Premium. Plus has a limited trial.", icon: "person")
                FlightRow(title: "What OpenAI gets", note: "Your voice and your screen during a call.", icon: "eye")
            case .router:
                FlightRow(title: "Pick any model", note: "Tested ones come first in the list.", icon: "square.grid.2x2")
                FlightRow(title: "Pay as you go", note: "Uses your OpenRouter credit.", icon: "creditcard")
                FlightRow(title: "What is shared", note: "OpenRouter and the model’s maker get your words and your screen. Your voice stays on this iPhone.", icon: "eye")
            }
        }
    }
}

/// The ways to connect one AI. A key is only ever read from the clipboard on a tap.
struct ConnectButtons: View {
    let brain: Brain
    /// Something that went wrong before this page knew of it.
    var fault: String?
    /// Says what was wrong with the key, or nothing once it is saved.
    let paste: (String) async -> String?
    let signIn: () -> Void
    let other: () -> Void
    @State private var trouble: String?
    @State private var checking = false
    @State private var fetched = false
    @State private var work: Task<Void, Never>?
    @Environment(\.openURL) private var open

    var body: some View {
        VStack(spacing: 6) {
            if let trouble = trouble ?? fault {
                Text(trouble).font(.subheadline.weight(.medium)).foregroundStyle(FlightPalette.stop).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 6).accessibilityIdentifier("router.trouble")
            }
            Group {
                switch brain {
                case .mix:
                    // Coming back from the Console, pasting is what is left to do.
                    if fetched || checking { main(checking ? "Checking…" : "Paste key", "router.paste", add) } else { main("Get my key", "router.console", console) }
                    if fetched || checking { small("Open the Claude Console", "router.console", console) } else { small("I have one, paste it", "router.paste", add) }
                case .skydive:
                    main("Sign in with ChatGPT", "router.signin", signIn)
                    small("Choose another AI", "router.other", other)
                case .router:
                    main(checking ? "Checking…" : "Sign in to OpenRouter", "router.signin") { trouble = nil; signIn() }
                    small("Paste a key instead", "router.paste", add)
                }
            }
            .disabled(checking)
            if brain == .skydive {
                Text("Independent app. The sign-in may say Codex.").font(.footnote).foregroundStyle(FlightPalette.detail)
            }
        }
        .onDisappear { work?.cancel() }
    }
    private func main(_ title: LocalizedStringKey, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(FlightButton()).accessibilityIdentifier(id)
    }
    private func small(_ title: LocalizedStringKey, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(FlightTextButton()).accessibilityIdentifier(id)
    }
    private func console() {
        fetched = true
        open(URL(string: "https://platform.claude.com/settings/keys")!)
    }
    private func add() {
        let key = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        checking = true
        trouble = nil
        work = Task {
            let answer = await paste(key)
            guard !Task.isCancelled else { return }
            trouble = answer
            checking = false
        }
    }
}

/// One model with what was measured, big enough to compare.
struct ModelCard: View {
    let model: RouterModel
    let word: LocalizedStringKey?
    let chosen: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    let names = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                    names {
                        Text(model.service == .claude ? model.name.replacingOccurrences(of: "Claude ", with: "") : model.name).font(.headline)
                        if let word { Text(word).font(.subheadline).foregroundStyle(FlightPalette.detail) }
                    }
                    Spacer(minLength: 0)
                    Circle().strokeBorder(chosen ? FlightPalette.ink : FlightPalette.detail.opacity(0.6), lineWidth: chosen ? 7 : 2).frame(width: 22, height: 22)
                }
                HStack(alignment: .top, spacing: 10) {
                    Fact(value: model.pace.map(ModelPrice.seconds), label: "a step")
                    Fact(value: model.passed.map { "\($0) of \(RouterModel.trials)" }, label: "tests passed")
                    Fact(value: model.each.map(ModelPrice.words), label: "a request")
                }
            }
            .padding(16).background(FlightPalette.surface, in: shape)
            .overlay { shape.strokeBorder(chosen ? FlightPalette.ink : FlightPalette.line, lineWidth: chosen ? 2 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("model." + model.id)
    }
}

/// The first screens. Nothing here touches the phone's controls.
struct Intro: View {
    @ObservedObject var model: FlightLive
    @Binding var step: IntroStep
    @Binding var pick: Brain
    /// Off behind another page, and while the app is away.
    var on = true
    let finish: () -> Void
    @State private var setup: RouterSetup?
    @State private var listing = false
    /// The logo on show. It goes round by itself until an AI is tapped.
    @State private var shown = Brain.skydive
    @State private var touched = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    private var linked: Bool { model.links.contains(pick) }

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome { SetupBar(step: step == .model ? 2 : 1, finished: false).padding(.horizontal, 24).padding(.top, 14) }
            Group {
                if step == .welcome {
                    // Without the room for the cloud, it shrinks and then goes.
                    ViewThatFits(in: .vertical) {
                        welcome(cloud: 190)
                        welcome(cloud: 104)
                        ScrollView { welcome() }.scrollBounceBehavior(.basedOnSize).fadesBelow()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) { page }
                            .frame(maxWidth: 520).frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 20)
                    }
                    .scrollBounceBehavior(.basedOnSize).fadesBelow()
                }
            }
            .id(step).transition(.opacity)
            VStack(spacing: 6) { buttons }
                .frame(maxWidth: 480).padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 14)
        }
        .animation(reduced ? nil : .smooth(duration: 0.3), value: step)
        .task(id: step == .welcome && on && !touched && !reduced) {
            guard step == .welcome, on, !touched, !reduced else { return }
            let round: [Brain] = [.skydive, .mix, .router]
            while (try? await Task.sleep(for: .seconds(3))) != nil { shown = round[((round.firstIndex(of: shown) ?? 0) + 1) % round.count] }
        }
        // Without motion it never goes round, so it shows the AI that is picked.
        .onChange(of: reduced, initial: true) { if reduced { shown = pick } }
        .onChange(of: model.links) { _, links in
            if step == .connect, links.contains(pick), model.brain == pick { step = .connected }
        }
        .sheet(isPresented: $listing) {
            FlightPage(title: "All models", id: "models.done", close: { listing = false }) {
                if let service = pick.service {
                    ModelList(hands: Binding(get: { (setup ?? .saved(service)).hands }, set: { choose($0); listing = false }))
                }
            }
        }
    }

    private func welcome(cloud: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cloud {
                Spacer(minLength: 12)
                LivingLogo(brain: shown, on: on).frame(width: cloud * 1.24, height: cloud * 1.24).padding(-cloud * 0.12).frame(maxWidth: .infinity)
                Spacer(minLength: 12)
            }
            FlightTitle(title: "Your iPhone,\nby voice", words: "Connect the AI you want to talk to. Add more any time.")
            icons.padding(.top, 32).padding(.bottom, 24)
        }
        .frame(maxWidth: 520).frame(maxWidth: .infinity).padding(.horizontal, 24)
    }
    private var icons: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        return layout {
            ForEach(Brain.allCases) { brain in
                let on = model.links.contains(brain), chosen = brain == pick
                Button { pick = brain; shown = brain; touched = true } label: {
                    VStack(spacing: 12) {
                        AIIcon(brain: brain)
                            .overlay {
                                if chosen { RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(FlightPalette.ink, lineWidth: 2.5).padding(-4.5) }
                            }
                            .overlay(alignment: .topTrailing) { if on { ConnectedMark() } }
                            .scaleEffect(brain == shown ? 1.07 : 1).offset(y: brain == shown ? -5 : 0)
                            .animation(reduced ? nil : .spring(duration: 0.5, bounce: 0.45), value: shown)
                        Text(brain.title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: type.isAccessibilitySize ? nil : .infinity).padding(.top, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(brain.title)
                .accessibilityValue(on ? "Connected" : "Not connected").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("intro." + brain.rawValue)
            }
        }
        .sensoryFeedback(.selection, trigger: pick)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .welcome: EmptyView()
        case .connect:
            AIIcon(brain: pick, size: 72)
            FlightTitle(title: model.signingIn ? "Finish signing in" : ConnectFacts.title(pick), words: model.signingIn ? "Approve in the browser, then come back here." : ConnectFacts.words(pick))
            if !model.signingIn { ConnectFacts(brain: pick) }
        case .connected:
            AIIcon(brain: pick, size: 72).overlay(alignment: .topTrailing) { ConnectedMark() }
            FlightTitle(title: "\(pick.title) is connected", words: pick == .mix ? "Your key works and is saved on this iPhone." : "Your sign-in is saved on this iPhone.")
            FlightSection {
                FlightRow(title: pick == .mix ? "API key" : "Sign-in", note: "Saved in the Keychain", icon: "key")
                if let service = pick.service { UsageLink(service: service) }
            }
        case .model:
            if let service = pick.service {
                AIIcon(brain: pick)
                FlightTitle(title: "Pick your model", words: "You can switch any time in Settings.")
                let hands = (setup ?? .saved(service)).hands, short = Array(RouterModel.tested(service).prefix(3))
                VStack(spacing: 10) {
                    ForEach(short) { one in ModelCard(model: one, word: Self.words[one.id], chosen: one.id == hands.id) { choose(one) } }
                    if !short.contains(where: { $0.id == hands.id }) { ModelCard(model: hands, word: "Your pick", chosen: true) {} }
                }
            }
        }
    }
    private static let words: [String: LocalizedStringKey] = [
        "claude-haiku-5-5": "Fastest", "claude-sonnet-5-6": "Balanced", "claude-opus-5-6": "Most careful",
        "openai/gpt-6.1-terra": "Quick", "deepseek/deepseek-v4.1-flash-1214": "Lower cost", "anthropic/claude-sonnet-5.6": "Balanced",
    ]
    private func choose(_ hands: RouterModel) {
        guard let service = pick.service, hands.service == service else { return }
        var next = RouterSetup.saved(service)
        next.hands = hands
        next.save()
        setup = next
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .welcome:
            next(linked ? "Continue with \(pick.title)" : "Connect \(pick.title)", id: "connect") {
                model.dismissError()
                if linked { model.use(pick); onward() } else { step = .connect }
            }
        case .connect:
            if model.signingIn {
                Button("Cancel", action: model.cancelSignIn).buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.stop")
            } else {
                ConnectButtons(brain: pick, fault: model.fault?.message, paste: { await model.connect(key: $0, to: pick) },
                               signIn: { model.signIn(pick) }, other: { model.dismissError(); step = .welcome }).id(pick)
            }
        case .connected:
            next(pick.routed ? "Pick a model" : "Continue", id: "continue", onward)
            Button("Disconnect") { model.signOut(pick); step = .welcome }.buttonStyle(FlightTextButton()).accessibilityIdentifier("flight.disconnect")
        case .model:
            next("Continue", id: "continue", finish)
            if pick == .router { Button("See all models") { listing = true }.buttonStyle(FlightTextButton()).accessibilityIdentifier("models.all") }
            Text("Measured by the original project through OpenRouter. Your numbers may differ.").font(.footnote).foregroundStyle(FlightPalette.detail)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func next(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(FlightButton()).accessibilityIdentifier("flight." + id)
    }
    /// Skydive is a model of its own, so there is nothing to pick.
    private func onward() {
        setup = nil
        if pick.routed { step = .model } else { finish() }
    }
}

struct UsageLink: View {
    let service: RouterService
    var body: some View {
        Link(destination: URL(string: service == .claude ? "https://platform.claude.com/usage" : "https://openrouter.ai/activity")!) {
            FlightRow(title: "Usage and spending limit", note: service == .claude ? "Opens the Claude Console" : "Opens openrouter.ai", icon: "creditcard") { RowArrow(leaves: true) }
        }
        .buttonStyle(RowButton())
    }
}
