import AVFAudio
import SwiftUI
import UIKit

/// A single owner-initiated path from local setup to live sharing. Opening a
/// sheet, closing Safari or returning from Settings never starts a session.
struct LiveView: View {
    @ObservedObject var model: FlightLive
    @ObservedObject var setup: FlightModel
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: Panel?
    @State private var page: AuthorizationPage?
    @State private var afterSheet: SettingsStep?
    @State private var showTest = false
    @AppStorage("flight.completedSetup") private var completedSetup = false
    /// The AI and its model were chosen once.
    @AppStorage("flight.introduced") private var introduced = false
    @State private var introStep = IntroStep.welcome
    @State private var picked: Brain?
    @AppStorage(SpeechChoice.speaks) private var speaks = false
    @State private var pendingCheck = false
    @State private var draft = ""
    /// Whole spins of the cloud, one for each tap.
    @State private var turns = 0.0
    @FocusState private var writing: Bool
    @State private var micDenied = AVAudioApplication.shared.recordPermission == .denied

    private enum Panel: Identifiable, Hashable {
        case settings, help, router(Brain)
        var id: Self { self }
    }

    private var idle: Bool {
        model.phase == .idle && !model.signingIn && !setup.busy && !setup.pairing
    }
    private var guided: Bool {
        guard !live else { return false }
        if model.supportStep != .idle { return true }
        guard model.phase == .idle || model.checking else { return false }
        return !completedSetup || !setup.paired || !model.signedIn || model.needsPairing || setup.repairSuggested
    }
    /// Connecting comes first. Anything about the phone itself goes before it.
    private var introducing: Bool {
        guided && !(introduced && model.signedIn) && model.phase == .idle && !setup.busy && !setup.pairing && setup.fault == nil
            && !setup.repairSuggested && !model.needsPairing && model.supportStep == .idle && (model.fault == nil || model.fault?.fix == .signIn)
    }
    private var back: (() -> Void)? {
        guard idle else { return nil }
        if introducing {
            guard introStep != .welcome else { return nil }
            return {
                model.dismissError()
                introStep = .welcome
            }
        }
        guard guided, model.signedIn, !setup.paired, setup.fault == nil, model.fault == nil else { return nil }
        return {
            picked = nil
            introStep = model.brain.routed ? .model : .welcome
            introduced = false
        }
    }
    /// Starts the intro over, at whichever AI is in use.
    private func reintroduce() {
        picked = nil
        introStep = .welcome
        introduced = false
    }
    /// A check may start by itself, once there is an AI to check for.
    private var mayCheck: Bool {
        pendingCheck && introduced && model.signedIn && scene == .active && idle && sheet == nil && !showTest
    }
    private var live: Bool { model.phase == .live }
    private var interrupted: Bool { idle && model.fault != nil }
    private var level: Double {
        model.level.isFinite ? max(0, min(1, Double(model.level))) : 0
    }
    private var paused: Bool { sheet != nil || page != nil || showTest || scene != .active }
    private var answer: String? {
        guard idle, setup.paired, model.signedIn, !interrupted, !micDenied,
            let text = model.lastAnswer, !text.isEmpty
        else { return nil }
        return text
    }
    /// What Skydive said last, while the call is open.
    private var said: String? {
        guard live, model.ask == nil, model.hold == nil, let text = model.lastAnswer, !text.isEmpty else { return nil }
        return text
    }
    private func send() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, model.reply(words) else { return }
        draft = ""
        writing = false
    }
    /// Set up, between calls, with nothing to fix.
    private var settled: Bool {
        idle && !interrupted && setup.paired && model.signedIn && !micDenied
    }
    private var elapsed: String {
        String(format: "%d:%02d", model.activeSeconds / 60, model.activeSeconds % 60)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header.padding(.leading, 22).padding(.trailing, 12).padding(.top, 6)
                if introducing {
                    Intro(model: model, step: $introStep, pick: Binding(get: { picked ?? model.brain }, set: { picked = $0 }), on: !paused, finish: { introduced = true })
                } else if guided {
                    FlightGuide(
                        model: model, device: setup,
                        finish: {
                            pendingCheck = false
                            model.dismissError()
                            completedSetup = true
                        }, test: { showTest = true })
                } else {
                    // Without the room, the same page scrolls.
                    ViewThatFits(in: .vertical) {
                        stage(airy: true)
                        ScrollView { stage(airy: false) }
                            .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(sharing ? .top : .bottom, for: .alignment).fadesBelow()
                    }
                    .frame(maxWidth: 520, maxHeight: .infinity)
                    VStack(spacing: 14) {
                        action
                        if !typeSize.isAccessibilitySize { disclosure }
                    }
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 14)
                }
            }
            .foregroundStyle(FlightPalette.ink)
            .background { FlightPalette.ground.ignoresSafeArea() }
            .animation(reduced ? nil : .smooth(duration: 0.32), value: model.phase)
            .toolbar(.hidden, for: .navigationBar)
            // The touch probe requires its window's root controller to be free
            // of presented controllers. Push it only after the sheet is gone.
            .navigationDestination(isPresented: $showTest) {
                FlightView(model: setup)
                    .navigationTitle("Test one tap")
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationBarBackButtonHidden(setup.busy || setup.pairing)
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .preferredColorScheme(.light)
        .tint(FlightPalette.ink)
        .sheet(item: $sheet, onDismiss: finishSheet) { panel in
            Group {
                switch panel {
                case .settings:
                    SettingsPage(
                        paired: setup.paired, signedIn: model.signedIn,
                        brain: model.brain, links: model.links, use: model.use,
                        go: { step in
                            afterSheet = step
                            sheet = nil
                        }, signOut: { model.signOut(model.brain); reintroduce() }, close: { sheet = nil })
                case .help: HelpPage { sheet = nil }
                case .router(let brain):
                    RouterPage(brain: brain, paste: { key in
                        let trouble = await model.connect(key: key, to: brain)
                        if trouble == nil, !Task.isCancelled { sheet = nil }
                        return trouble
                    }, signIn: {
                        // The browser needs the screen this page is on.
                        afterSheet = .signIn(brain)
                        sheet = nil
                    }, close: { sheet = nil })
                }
            }
        }
        // Another AI may have been chosen in Settings meanwhile.
        .onChange(of: model.brain) { _, brain in
            picked = nil
            if introStep == .model, !brain.routed { introStep = .welcome }
        }
        .onChange(of: introducing) { _, showing in
            if !showing {
                picked = nil
                introStep = .welcome
            } else if model.fault != nil {
                // The sign-in ran out. Its page says so.
                picked = model.loginFailed ?? model.brain
                introStep = .connect
            }
        }
        .onChange(of: setup.paired) { _, paired in
            model.pairingChanged()
            pendingCheck = paired
            completedSetup = false
        }
        .onAppear {
            // Setup often ends in a restart. Pick it up where it stopped.
            if setup.paired && !completedSetup { pendingCheck = true }
            // Set up before there was an intro.
            if completedSetup || setup.paired && model.signedIn { introduced = true }
        }
        .onChange(of: setup.pairingRevision) { _, _ in
            // A successful replacement keeps paired == true. It must still
            // invalidate the previous session and verify the new trust.
            model.pairingChanged()
            completedSetup = false
            pendingCheck = true
        }
        .onChange(of: model.needsPairing) { _, needed in
            if needed { completedSetup = false }
        }
        .task(id: mayCheck) {
            guard mayCheck, setup.paired else { return }
            // Returning from Settings can produce more than one activation.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard mayCheck, setup.paired,
                UIApplication.shared.isProtectedDataAvailable
            else { return }
            pendingCheck = false
            model.checkConnection()
        }
        .onChange(of: CallRequest.shared.asked != nil && scene == .active, initial: true) { _, waiting in
            if waiting, let action = CallRequest.shared.take() { Task { await pressed(action) } }
        }
        .onChange(of: model.supportStep) { _, step in
            if step == .offer { completedSetup = false }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { micDenied = AVAudioApplication.shared.recordPermission == .denied }
        }
        .onChange(of: model.account.browserURL) { _, url in
            page = url.map { AuthorizationPage(url: $0) }
        }
        .sheet(
            item: $page,
            onDismiss: {
                if model.account.browserURL != nil { model.cancelSignIn() }
            }
        ) { login in
            LoginSheet(url: login.url).ignoresSafeArea()
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if let back {
                tool("Back", "chevron.left", id: "flight.back", perform: back).padding(.leading, -12)
            } else {
              HStack(spacing: 6) {
                FlightPointer().fill(FlightPalette.ink).frame(width: 17, height: 17).accessibilityHidden(true)
                Text("Mobile Dive").font(.headline).tracking(-0.3)
                    .lineLimit(1).minimumScaleFactor(0.72).accessibilityAddTraits(.isHeader)
              }
            }
            Spacer(minLength: 8)
            if live {
                HStack(spacing: 7) {
                    Circle().fill(FlightPalette.stop).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(elapsed).font(.subheadline.weight(.medium)).monospacedDigit()
                }
                .padding(.trailing, 10).accessibilityElement(children: .combine).accessibilityLabel("Call time \(elapsed)")
            }
            if idle {
                tool("Help", "questionmark", id: "flight.help") { sheet = .help }
                tool("Settings", "gearshape", id: "flight.settings") { sheet = .settings }
                if canSkip {
                    tool("Close setup", "xmark", id: "flight.skip") {
                        pendingCheck = false
                        model.dismissError()
                        introduced = true
                        completedSetup = true
                    }
                }
            }
        }
        .frame(minHeight: 44).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    /// Setup was finished before, and only opened again.
    private var canSkip: Bool {
        guided && setup.paired && model.signedIn && model.supportStep != .offer && !model.needsPairing && !setup.repairSuggested
    }
    private func tool(_ name: LocalizedStringKey, _ icon: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: icon) }
            .buttonStyle(FlightIconButton()).accessibilityLabel(name).accessibilityIdentifier(id)
    }

    /// The panel covers the lower part of the screen, so its steps go on top.
    private var sharing: Bool { model.phase == .sharing || !model.todo.isEmpty }

    @ViewBuilder private func stage(airy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if sharing {
                FlightTitle(title: headline).padding(.bottom, 28)
                FlightSteps(steps: model.todo.isEmpty ? SharePanel.steps : model.todo, now: model.todo.isEmpty ? 0 : model.todoNow)
                if airy { Spacer(minLength: 0) }
            } else {
                if airy { Spacer(minLength: 8) }
                if !typeSize.isAccessibilitySize || live { orb.frame(maxWidth: .infinity) }
                if airy { Spacer(minLength: 8) }
                message.padding(.top, airy ? 0 : 28)
                if typeSize.isAccessibilitySize { disclosure.padding(.top, 20) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.top, sharing ? 28 : 12).padding(.bottom, 12)
    }

    private var orb: some View {
        let size: CGFloat = typeSize.isAccessibilitySize ? 96 : answer != nil || said != nil || model.ask != nil ? 132 : interrupted ? 0 : 216
        return FlightCloud(level: level, live: live, moving: !idle, paused: paused)
            .frame(width: size, height: size).opacity(size == 0 ? 0 : 1)
            .contentShape(Circle())
            .rotationEffect(.degrees(turns * 360))
            .onTapGesture {
                reset()
                withAnimation(reduced ? nil : .spring(duration: 0.7, bounce: 0.32)) { turns += 1 }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: turns)
            .modifier(FlightBob(on: idle && !interrupted && !paused))
    }
    /// Put away the last answer, error or check and return to "Ready when you are".
    private func reset() {
        guard idle else { return }
        withAnimation(reduced ? nil : .smooth(duration: 0.32)) { model.clear() }
    }

    private var headline: String {
        if setup.pairing || setup.busy { return setup.title }
        if model.signingIn { return "Finish signing in" }
        switch model.phase {
        case .idle:
            if interrupted, let fault = model.fault { return fault.title }
            if micDenied { return "Turn on the microphone" }
            if model.checked { return "Connection works" }
            return "Ready when you are"
        case .waking, .connecting: return model.checking ? "Checking your iPhone" : "Getting ready"
        case .sharing: return "Share your screen"
        case .live: return model.ask != nil ? "Allow this step?" : model.hold != nil ? "One moment" : "Listening"
        case .testing: return "Checking your iPhone"
        case .stopping: return model.status.isEmpty ? "Ending the call" : "Getting ready"
        }
    }
    private var detail: String {
        if setup.pairing || setup.busy { return setup.info }
        if model.signingIn { return "Approve in the browser, then come back here." }
        if interrupted { return model.fault?.message ?? "" }
        if !model.status.isEmpty && model.phase != .idle { return model.status }
        switch model.phase {
        case .idle: return micDenied ? "\(model.brain.name) needs to hear you." : model.checked ? "\(model.brain.name) can control this iPhone. The local VPN is off again." : ""
        case .live: return model.hold ?? "Use any app. Come back here to reply or stop."
        case .waking, .connecting, .testing: return "Keep Mobile Dive open."
        case .sharing, .stopping: return ""
        }
    }
    @ViewBuilder private var message: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let answer {
                spoken(answer).accessibilityAction(named: "Clear answer", reset).accessibilityIdentifier("flight.answer")
                MakerLinks()
            } else if let ask = model.ask, live {
                FlightTitle(title: headline)
                Text(verbatim: ask.text).font(.title3).lineSpacing(3).privacySensitive()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("flight.ask")
            } else if let said {
                spoken(said).accessibilityIdentifier("flight.said")
            } else {
                FlightTitle(title: headline, words: detail)
                if settled && !model.checked { Prompts() }
                if interrupted, let fault = model.fault {
                    FaultSteps(fault: fault).padding(.top, 14)
                    HStack(spacing: 18) {
                        FaultDetailsButton(fault: fault, report: model.report)
                        Button("Dismiss", action: model.dismissError)
                            .buttonStyle(FlightTextButton()).accessibilityIdentifier("flight.dismiss")
                    }
                    .padding(.leading, -6).padding(.top, 6)
                }
            }
        }
    }
    /// Short answers are big. Long ones are for reading.
    private func spoken(_ words: String) -> some View {
        Text(verbatim: words)
            .font(words.count > 160 ? .body : words.count > 60 ? .title2.weight(.semibold) : .largeTitle.weight(.semibold))
            .tracking(words.count > 160 ? 0 : -0.6).lineSpacing(words.count > 160 ? 4 : 1)
            .textSelection(.enabled).privacySensitive()
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var answering: some View {
        let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 4) {
            TextField("Reply to \(model.brain.name)", text: $draft, axis: .vertical).lineLimit(1...4)
                .focused($writing).submitLabel(.send)
                .onChange(of: draft) { _, text in
                    if text.hasSuffix("\n") { send() }
                }
                .padding(.leading, 20).padding(.vertical, 17)
                .accessibilityIdentifier("flight.reply")
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(empty ? FlightPalette.detail : FlightPalette.ground)
                    .frame(width: 38, height: 38).background(empty ? FlightPalette.soft : FlightPalette.ink, in: Circle())
                    .frame(width: 58, height: 56).contentShape(Rectangle())
            }
            .disabled(empty)
            .accessibilityLabel("Send").accessibilityIdentifier("flight.send")
        }
        .flightCard(radius: 29)
    }

    @ViewBuilder private var action: some View {
        if live, model.ask != nil {
            HStack(spacing: 10) {
                Button("Don’t Allow") { model.allow(false) }.buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.deny")
                Button("Allow") { model.allow(true) }.buttonStyle(FlightButton()).accessibilityIdentifier("flight.allow")
            }
            Button("Stop \(model.brain.name)", action: model.stop).buttonStyle(FlightTextButton(color: FlightPalette.stop))
                .accessibilityIdentifier("flight.stop")
        } else if live {
            answering
            primary("Stop \(model.brain.name)", id: "stop", tone: .stop, perform: model.stop)
        } else if !idle {
            primary("Cancel", id: "stop", tone: .quiet) {
                if setup.pairing || setup.busy {
                    setup.stop()
                } else if model.signingIn {
                    model.cancelSignIn()
                } else {
                    model.stop()
                }
            }.disabled(model.phase == .stopping || model.supportStep == .installing)
        } else if interrupted, let fault = model.fault, fault.fix == .appSettings {
            primary("Open Settings", id: "settings.open", perform: AppSettings.open)
        } else if interrupted, let fault = model.fault, fault.fix == .pair {
            primary("Pair again", id: "repair", perform: setup.pair)
        } else if !model.signedIn {
            primary("Connect \(model.brain.account)", id: "connect") { sheet = .router(model.brain) }
        } else if interrupted, model.fault?.fix == .signIn, let brain = model.loginFailed ?? (model.brain.routed ? model.brain : nil) {
            // Another try with the same key or sign-in wouldn't help.
            primary("Connect \(brain.account)", id: "connect") { sheet = .router(brain) }
        } else if micDenied {
            primary("Open Settings", id: "microphone", perform: AppSettings.open)
        } else {
            HStack(spacing: 10) {
                primary(interrupted ? "Try again" : model.brain.routed ? "Start talking" : "Start Skydive", id: "start", perform: model.start)
                if !interrupted { SpeakButton() }
            }
        }
    }
    private func primary(_ name: String, id: String, tone: FlightButton.Tone = .primary, perform: @escaping () -> Void) -> some View {
        Button(name, action: perform).buttonStyle(FlightButton(tone)).accessibilityIdentifier("flight." + id)
    }
    @ViewBuilder private var disclosure: some View {
        if settled {
            Text(voiceNote ?? Self.shared(model.brain))
                .font(.footnote).foregroundStyle(FlightPalette.detail).lineSpacing(2).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .center)
                .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .center)
        }
    }
    private static func shared(_ brain: Brain) -> String {
        switch brain {
        case .mix: "Claude gets your screen and your words during a call. Your voice stays on this iPhone."
        case .skydive: "OpenAI sees your screen and hears you during a call."
        case .router: "OpenRouter and the model’s maker get your screen and your words during a call. Your voice stays on this iPhone."
        }
    }
    /// Only while the voice for spoken replies is on its way.
    private var voiceNote: String? {
        if speaks, case .loading = BetterVoice.shared.state { return "Getting the voice ready… \(BetterVoice.shared.percent)%" }
        return nil
    }

    /// Control Center, the Action button or Siri. Unfinished setup just stays on screen.
    private func pressed(_ action: CallRequest.Action) async {
        if live {
            if action == .toggle { model.stop() }
            return
        }
        guard model.phase == .idle else { return }
        afterSheet = nil
        sheet = nil
        // A page may be closing, or the last call.
        for _ in 0..<50 where !(model.phase == .idle && UIApplication.shared.applicationState == .active) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !guided, idle, page == nil, !showTest else { return }
        model.start()
    }

    private func finishSheet() {
        let action = afterSheet
        afterSheet = nil
        guard scene == .active, UIApplication.shared.isProtectedDataAvailable,
            idle, !showTest, page == nil
        else { return }
        switch action {
        case .connect(let brain): sheet = .router(brain)
        case .signIn(let brain): model.signIn(brain)
        case .pair: setup.pair()
        case .guide:
            model.pairingChanged()
            completedSetup = false
            reintroduce()
        case .check: model.checkConnection()
        case .test: showTest = true
        case .forget: setup.forget()
        case nil: break
        }
    }
}

/// The steps in iOS's own sharing panel.
enum SharePanel {
    static let steps = ["Turn on **Microphone**.", "Choose **Share Entire Screen**.", "Tap outside the panel to close it."]
}

/// Something to say, one idea at a time.
private struct Prompts: View {
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Text("Try “\(Suggestion.all[index].words)”").font(.title3).foregroundStyle(FlightPalette.detail).lineSpacing(2)
            .id(index).transition(.opacity)
            // Room for the longest, so nothing jumps.
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            .task {
                guard !reduced else { return }
                while (try? await Task.sleep(for: .seconds(4))) != nil {
                    withAnimation(.easeInOut(duration: 0.5)) { index = (index + 1) % Suggestion.all.count }
                }
            }
    }
}

/// Replies out loud, beside the button that starts a call.
private struct SpeakButton: View {
    @AppStorage(SpeechChoice.speaks) private var speaks = false
    var body: some View {
        Button { speaks.toggle() } label: {
            Image(systemName: speaks ? "speaker.wave.2.fill" : "speaker.slash").contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(FlightIconButton(filled: true, size: 58))
        .sensoryFeedback(.selection, trigger: speaks)
        .task(id: speaks) { if speaks { BetterVoice.shared.get() } }
        .accessibilityLabel("Speak replies").accessibilityValue(speaks ? "On" : "Off").accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("flight.speak")
    }
}

/// Quiet, and only after a call.
private struct MakerLinks: View {
    var body: some View {
        HStack(spacing: 20) {
            Link("Follow @pallavmac", destination: Maker.x).accessibilityIdentifier("flight.x")
            Link("Buy me a coffee", destination: Maker.coffee).accessibilityIdentifier("flight.coffee")
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(FlightPalette.detail).frame(minHeight: 44)
    }
}
enum Maker {
    static let x = URL(string: "https://x.com/pallavmac")!
    static let coffee = URL(string: "https://buymeacoffee.com/pallavag")!
}
