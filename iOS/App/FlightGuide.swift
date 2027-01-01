import SwiftUI
import UIKit

/// Each screen follows a real setup milestone. Only the owner can approve
/// pairing, the local VPN, installation or account access.
struct FlightGuide: View {
    @ObservedObject var model: FlightLive
    @ObservedObject var device: FlightModel
    let finish: () -> Void
    let test: () -> Void
    /// Opens the page about OpenRouter, once it was picked.
    let router: () -> Void
    /// Lists the ways to do without ChatGPT.
    let more: () -> Void
    private let mind = PhoneMind.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var scene
    @State private var showingDetails = false
    @State private var recheck = false
    /// Nothing until the owner picks. Then true for a relay, false for the VPN.
    @AppStorage(RelayRoute.onKey) private var picked: Bool?
    @AppStorage(Computer.key) private var computers = Data()
    private var relay: Bool { picked ?? false }
    private var busy: Bool { device.pairing || device.busy || model.phase != .idle || model.signingIn }
    private var repair: Bool { model.needsPairing || device.repairSuggested }
    /// The latest failure from pairing, the tap test or the connection check.
    private var fault: FlightFault? { busy ? nil : device.fault ?? model.fault }
    private var report: String { device.fault != nil ? device.report : model.report }
    private var offer: Bool { model.supportStep == .offer && !busy && fault == nil }
    private var verified: Bool { !repair && model.readyForLogin && !busy && fault == nil }
    private var complete: Bool { verified && model.signedIn }
    private var step: Int { !device.paired || device.pairing || repair ? 1 : (verified || model.signingIn ? 3 : 2) }
    /// Before a check, the owner says how Skydive gets to this iPhone.
    private var choosing: Bool { device.paired && !busy && !repair && !offer && !verified && fault == nil }
    private var fresh: Bool { !device.paired && !busy && fault == nil }

    /// One screen: what is going on, and what to do about it.
    private struct Page: Equatable {
        var title: String
        var words = ""
        var steps = [String]()
        var now: Int?
        var note = ""
    }
    private var page: Page {
        if device.pairing && device.listed {
            return Page(title: "Approve in Settings", steps: Pairing.steps, now: nil)
        }
        if device.pairing || device.busy { return Page(title: device.title, words: device.info) }
        if let fault { return Page(title: fault.title, words: fault.message, steps: fault.steps) }
        if repair && !busy {
            return Page(title: "Pair this iPhone again", words: "iOS no longer accepts the saved pairing. You stay signed in.", steps: ["Tap **Pair again**."] + Pairing.steps)
        }
        if model.signingIn { return Page(title: "Finish signing in", words: "Approve in the browser, then come back here.") }
        if model.supportStep.busy { return Page(title: "Preparing your iPhone", words: "Keep Mobile Dive open. This happens once.") }
        if busy {
            if !model.todo.isEmpty {
                // The last step always turns the network on again.
                let online = model.todoNow == model.todo.count - 1
                return Page(title: online ? "Go back online" : "Go offline for a moment", words: online ? "" : "iOS can’t open its controls on cellular alone.", steps: model.todo, now: model.todoNow)
            }
            return Page(title: "Checking your iPhone", words: relay ? "Keep Mobile Dive open." : "If iOS asks to add a VPN, tap Allow and enter your passcode.", note: model.status)
        }
        if fresh {
            return Page(title: device.title.isEmpty ? "Your iPhone,\nby voice" : device.title,
                words: device.info.isEmpty ? "Say what you need. Skydive opens apps, taps and types for you." : device.info,
                steps: ["**Pair.** Approve Mobile Dive in Settings.", "**Check.** Make sure it can tap and type.", "**Connect.** Sign in with ChatGPT."], now: 0,
                note: "You need Wi-Fi. The pairing stays on this iPhone.")
        }
        if offer {
            return Page(title: "One small download", words: "Apple’s control files let Skydive tap, type and switch apps. iOS needs them once.",
                note: "20.5 MB from GitHub or jsDelivr. Apple gets device details to approve them.")
        }
        if complete { return Page(title: "You’re all set", words: "Start a call, share your screen and say what you need.", note: "iOS asks for your screen and microphone every time.") }
        if verified {
            if model.brain == .phone { return local }
            return model.brain.routed
                ? Page(title: "Connect OpenRouter", words: "Your iPhone is ready. Connect the account that runs your own models.")
                : Page(title: "Connect ChatGPT", words: "Your iPhone is ready. Skydive comes with ChatGPT Pro and Business Premium. Plus has a limited trial.",
                    note: "Independent app. Sign-in may say Codex.")
        }
        return Page(title: "Check your iPhone", words: "Pick how Skydive connects, then make sure it can tap and type here.",
            steps: relay ? ["Start the relay on your computer.", "Run **dive pair** on it and paste the code above, or type its address.", "Tap **Check connection**."]
                : ["Tap **Check connection**.", "If iOS asks to add a VPN, tap **Allow** and enter your passcode.", "Keep Mobile Dive open until it’s done."],
            note: "Setup may download 20.5 MB and send device details to Apple.")
    }

    /// Everything about getting the AI on this iPhone, on the page itself.
    private var local: Page {
        let wait = mind.held ? "This happens once. You can use other apps meanwhile." : "This happens once. Keep Mobile Dive open."
        return switch mind.state {
        case .downloading: Page(title: "Downloading the AI", words: wait)
        case .preparing: Page(title: "Fitting it to your iPhone", words: wait)
        case .failed(let why): Page(title: mind.jammed ? "The AI didn’t open" : "That didn’t work", words: why)
        default: PhoneMind.here
            ? Page(title: "Set up the AI", words: "iOS fits it to this iPhone, once. It takes about \(PhoneMind.minutes) minutes.")
            : Page(title: "Get the AI", words: "\(PhoneMind.size) GB from GitHub, best on Wi-Fi. Then about \(PhoneMind.minutes) minutes of setup, once.")
        }
    }
    private var fetching: Bool { verified && model.brain == .phone && !model.signedIn }

    var body: some View {
        let page = page
        VStack(spacing: 0) {
            SetupBar(step: step, finished: complete).padding(.horizontal, 24).padding(.top, 14)
            Group {
                if fresh || complete {
                    // The first and the last page. Without the room they scroll.
                    ViewThatFits(in: .vertical) {
                        hero(page, cloud: 180)
                        hero(page, cloud: 104)
                        ScrollView { hero(page) }.scrollBounceBehavior(.basedOnSize).fadesBelow()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView { details(page) }.scrollBounceBehavior(.basedOnSize).fadesBelow()
                }
            }
            .id(page.title)
            .transition(.opacity)
            VStack(spacing: 8) {
                if busy && !model.supportStep.busy && page.now == nil || device.listed { waiting(page) }
                mainButton
                smaller.buttonStyle(FlightTextButton())
                if !type.isAccessibilitySize { footer(page.note) }
            }
            .frame(maxWidth: 480).padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 14)
        }
        .animation(reduced ? nil : .smooth(duration: 0.3), value: page.title)
        .sheet(
            isPresented: $showingDetails,
            onDismiss: {
                defer { recheck = false }
                if recheck && offer && scene == .active { model.checkConnection() }
            }
        ) {
            FlightPage(title: "The download", id: "flight.details.done", close: { showingDetails = false }) {
                FlightSection {
                    FlightRow(title: "What it is", note: "Apple’s Developer Disk Image. Use it only if you’re authorized to use Apple’s developer tools.", icon: "iphone")
                    FlightRow(title: "Where it comes from", note: "The doronz88 mirror on GitHub, or its copy on jsDelivr. Every file is checked against Xcode 27C47.", icon: "arrow.down")
                    FlightRow(title: "What Apple gets", note: "Device identifiers, to approve the files. Never your screen or microphone.", icon: "lock")
                    FlightRow(title: "Your own VPN", note: relay ? "It stays on." : "It stays on until the download is done.", icon: "network")
                }
                Button("Check again") {
                    recheck = true
                    showingDetails = false
                }
                .buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.recheck")
            }
            .presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(0.7), .large])
        }
    }

    private func hero(_ page: Page, cloud: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cloud {
                Spacer(minLength: 20)
                FlightCloud(symbol: complete ? "checkmark" : nil, paused: true).modifier(FlightBob(on: scene == .active))
                    .frame(width: cloud, height: cloud).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            details(page)
        }
    }
    private func details(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            FlightTitle(title: page.title, words: page.words)
            if let progress = model.supportStep.progress { preparing(model.checked ? 1 : progress) }
            if fetching { MindProgress() }
            if choosing { ways }
            if !page.steps.isEmpty {
                FlightSteps(steps: page.steps, now: page.now)
                    .accessibilityIdentifier(fault == nil ? "flight.steps" : "flight.fault.steps")
            }
            if device.pairing && device.listed { Pairing.Help() }
            if type.isAccessibilitySize { footer(page.note) }
        }
        .frame(maxWidth: 520).frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
    }
    private var ways: some View {
        let hint = relay ? RelayComputers.hint(computers).trimmingCharacters(in: .whitespaces) : ""
        return FlightSection(footer: hint.isEmpty ? nil : "\(hint)") {
            way("VPN on this iPhone", "Nothing else to set up. It may disconnect your own VPN.", "network", id: "vpn", relay: false)
            way("Relay on your computer", "No VPN is added. The computer has to be on and in reach.", "point.3.connected.trianglepath.dotted", id: "relay", relay: true)
            if relay {
                RelayComputers()
                Link(destination: FlightFault.relayGuide) { FlightRow(title: "How to start a relay", icon: "book") { RowArrow(leaves: true) } }
                    .buttonStyle(RowButton()).accessibilityIdentifier("flight.way.guide")
            }
        }
    }
    private func way(_ title: LocalizedStringKey, _ note: LocalizedStringKey, _ icon: String, id: String, relay: Bool) -> some View {
        Button { picked = relay } label: {
            FlightRow(title: title, note: note, icon: icon) {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).opacity(self.relay == relay ? 1 : 0)
            }
        }
        .buttonStyle(RowButton()).accessibilityAddTraits(self.relay == relay ? .isSelected : [])
        .accessibilityIdentifier("flight.way." + id)
    }
    private func preparing(_ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: value).progressViewStyle(SetupTrack())
                .accessibilityLabel("Setup progress").accessibilityIdentifier("flight.preparation.progress")
                .animation(reduced ? nil : .easeOut(duration: 0.23), value: value)
            Text(model.supportStep.words).font(.subheadline).foregroundStyle(FlightPalette.detail)
                .contentTransition(.opacity)
        }
    }
    private func waiting(_ page: Page) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(FlightPalette.detail)
            Text(device.listed ? "Waiting for your approval" : page.note.isEmpty ? "One moment" : page.note)
        }
        .font(.subheadline).foregroundStyle(FlightPalette.detail).padding(.bottom, 8).accessibilityElement(children: .combine)
    }
    @ViewBuilder private func footer(_ note: String) -> some View {
        if !note.isEmpty && !busy {
            Text(note).font(.footnote).foregroundStyle(FlightPalette.detail).lineSpacing(2)
                .multilineTextAlignment(type.isAccessibilitySize ? .leading : .center)
                .padding(.horizontal, type.isAccessibilitySize ? 0 : 12).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private var smaller: some View {
        if let fault {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { choices(fault) }
                VStack(spacing: 0) { choices(fault) }
            }
        } else if repair && !busy {
            Button("Check again", action: check).accessibilityIdentifier("flight.recheck")
        } else if complete {
            Button("Test one tap", action: test).accessibilityIdentifier("flight.guide.tap")
        } else if offer {
            Button("About this download") { showingDetails = true }.accessibilityIdentifier("flight.details")
        } else if verified || fault?.fix == .signIn {
            otherAccount
        }
    }
    @ViewBuilder private func choices(_ fault: FlightFault) -> some View {
        Group {
            if fault.fix == .appSettings {
                Button("Try again") { device.paired ? check() : device.pair() }.accessibilityIdentifier("flight.recheck")
            } else if device.paired && fault.fix != .retry && fault.fix != .prepare {
                Button("Check again", action: check).accessibilityIdentifier("flight.recheck")
            }
            if device.paired && fault.aboutRoute {
                Button("Connect another way") {
                    device.dismissFault()
                    model.dismissError()
                }
                .accessibilityIdentifier("flight.ways")
            }
            FaultDetailsButton(fault: fault, report: report)
        }
        .lineLimit(1).fixedSize()
    }
    @ViewBuilder private var mainButton: some View {
        if busy {
            if model.supportStep == .installing || model.phase == .stopping {
                Color.clear.frame(height: 58).accessibilityHidden(true)
            } else {
                button("Cancel", "stop", .quiet) {
                    if device.pairing || device.busy {
                        device.stop()
                    } else if model.signingIn {
                        model.cancelSignIn()
                    } else {
                        model.stop()
                    }
                }
            }
        } else if let fault, fault.fix != .none {
            switch fault.fix {
            case .pair: button("Pair again", "repair", action: device.pair)
            case .appSettings: button("Open Settings", "settings.open", action: AppSettings.open)
            case .signIn: account
            case .prepare where model.supportStep == .offer:
                button("Try again", "prepare", action: model.prepareControls)
            default:
                if device.paired { button("Try again", "verify", action: check) }
                else { button("Pair this iPhone", "pair", action: device.pair) }
            }
        } else if repair {
            button("Pair again", "repair", action: device.pair)
        } else if !device.paired {
            button("Pair this iPhone", "pair", action: device.pair)
        } else if offer {
            button("Download and install", "prepare", action: model.prepareControls)
        } else if !verified {
            button("Check connection", "verify", action: check)
                .disabled(relay && Computer.list(computers).flatMap(\.relays).isEmpty)
        } else if !model.signedIn {
            account
        } else {
            button("Done", "finish", action: finish)
        }
    }
    /// Any of the three is enough.
    @ViewBuilder private var account: some View {
        if model.brain == .phone {
            switch mind.state {
            case .downloading: button("Stop", "mind.stop", .quiet, action: mind.stop)
            case .preparing: EmptyView()
            case .failed: button(mind.jammed ? "Set up again" : "Try again", "connect", action: mind.prepare)
            default: button(PhoneMind.here ? "Set up" : "Download", "connect", action: mind.prepare)
            }
        }
        else if model.brain.routed { button("Connect OpenRouter", "connect", action: router) }
        else { button("Sign in with ChatGPT", "connect") { model.signIn() } }
    }
    @ViewBuilder private var otherAccount: some View {
        if model.brain.own {
            HStack(spacing: 22) {
                Button("Use ChatGPT instead") { model.use(.skydive) }.accessibilityIdentifier("flight.connect.other")
                if fetching, case .failed = mind.state { CopyButton() }
            }
        } else {
            Button("More options", action: more).buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.options")
        }
    }
    private func check() {
        if choosing { picked = relay }
        device.repairSuggested = false
        device.dismissFault()
        model.checkConnection()
    }
    private func button(_ label: LocalizedStringKey, _ id: String, _ tone: FlightButton.Tone = .primary, action: @escaping () -> Void) -> some View {
        Button(label, action: action).buttonStyle(FlightButton(tone)).accessibilityIdentifier("flight." + id)
    }
}

/// Everything about approving Mobile Dive in Settings, for setup and Help.
enum Pairing {
    static let steps = ["Open **Settings › Privacy & Security**.", "At the bottom, tap **Developer Mode**.", "Choose **Mobile Dive** and approve."]
    static let missing = "Wait 10 seconds with Mobile Dive open. Then close Settings from the app switcher and open it again."
    static let restart = "Restart, unlock and tap **Turn On**. Then open Mobile Dive and pair again."

    struct Help: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                line("No Developer Mode?", missing)
                line("Asked to restart?", restart)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).flightCard()
        }
        private func line(_ title: LocalizedStringKey, _ words: String) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(FlightSteps.styled(words)).font(.subheadline).foregroundStyle(FlightPalette.detail).lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
        }
    }
}

/// How much of setup is left, at a glance.
private struct SetupBar: View {
    let step: Int
    let finished: Bool
    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { index in
                Capsule().fill(finished || index <= step ? FlightPalette.ink : FlightPalette.line).frame(height: 3)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(finished ? "Setup complete" : "Step \(step) of 3")
    }
}

/// Keep a single native progress element. The track itself is decoration.
struct SetupTrack: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule().fill(FlightPalette.line)
            .overlay(alignment: .leading) {
                GeometryReader { track in
                    Capsule().fill(FlightPalette.ink).frame(width: track.size.width * (configuration.fractionCompleted ?? 0))
                }
            }
            .frame(height: 6)
    }
}
