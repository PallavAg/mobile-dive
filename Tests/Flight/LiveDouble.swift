#if !targetEnvironment(simulator)
#error("Never build the isolated Flight doubles on a device")
#endif
import SwiftUI

// No account, browser, microphone, screen share, network or native input code.
struct AuthorizationPage: Identifiable {
    let url: URL
    let id = UUID()
}
struct LoginSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button("Close offline sign-in") { dismiss() }.accessibilityIdentifier("test.closeLogin")
    }
}
@MainActor @Observable final class OfflineAccount {
    var browserURL: URL?
}
// The device self-check is not part of this target. Its place shows stills of
// pages that otherwise need taps to reach.
struct SelfCheckView: View {
    let kind: String
    let model: FlightModel
    let live: FlightLive
    var body: some View {
        if kind == "tap" {
            NavigationStack {
                FlightView(model: model).navigationTitle("Test one tap").navigationBarTitleDisplayMode(.inline)
            }.task { try? await Task.sleep(for: .milliseconds(500)); if ProcessInfo.processInfo.arguments.contains("--test-tap-fault") { model.test() } }
        } else if kind == "pairing" {
            LiveView(model: live, setup: model).task { model.pair() }
        } else {
            FlightPalette.ground.ignoresSafeArea().sheet(isPresented: .constant(true)) { sheet }
        }
    }
    @ViewBuilder private var sheet: some View {
        switch kind {
        case "report": FaultSheet(fault: .notFound, report: FlightPath.sample(.notFound))
        case "help": HelpPage {}
        case "router": RouterPage(connect: {}, paste: { _ in nil }, close: {})
        case "settings", "settings-new":
            SettingsPage(paired: kind == "settings", signedIn: kind == "settings", canSignIn: false, brain: .skydive, use: { _ in }, go: { _ in }, signOut: {}, close: {})
        default:
            NavigationStack(path: .constant([kind])) { Color.clear.navigationDestination(for: String.self) { _ in inner } }
                .foregroundStyle(FlightPalette.ink).tint(FlightPalette.ink)
        }
    }
    @ViewBuilder private var inner: some View {
        switch kind {
        case "connection": ConnectionPage(paired: true) { _ in }
        case "keyboard": KeyboardPage(selected: .constant(TypingLayout.defaultID))
        case "ai": YourAIPage(brain: .skydive) { _ in }
        case "mix": YourAIPage(brain: .mix) { _ in }
        case "mind": YourAIPage(brain: .phone) { _ in }
        case "action", "control", "siri": StartWayPage(way: StartWay(rawValue: kind)!)
        default: TopicPage(topic: (Topic.talk + Topic.setup).first { $0.id == kind }!)
        }
    }
}
enum SelfCheck {
    static var requested: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--test-open"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
}

/// No key and no network here.
enum RouterVault { static func read() -> String? { nil } }
enum RouterProbe {
    enum Outcome { case hit(seconds: Double), turned(pixels: Bool), missed, failed(String) }
    static func run(_ setup: RouterSetup) async -> Outcome { .hit(seconds: 1.2) }
}

/// The AI on this phone, without its files.
@MainActor @Observable final class PhoneMind {
    static let shared = PhoneMind()
    enum State: Equatable { case missing, waiting, downloading(Int64), preparing(Date, part: Int), ready, failed(String) }
    /// `--test-mind…` starts with it picked. Otherwise it is there for the asking.
    static let asked = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--test-mind") }
    var state: State = switch asked {
    case "--test-mind", "--test-mind-again": .ready
    case "--test-mind-load": .downloading(1_240_000_000)
    case "--test-mind-setup": .preparing(.now.addingTimeInterval(-192), part: 1)
    case "--test-mind-failed": .failed("Free up 3 GB on this iPhone, then try again.")
    default: .waiting
    }
    var tested: String?
    var testing = false
    var thinks = false
    var present: Bool { state != .missing }
    let held = true
    static let minutes = 10
    static let usual = 600.0, mend = 90.0
    let mending: Date? = nil
    let again: Date? = ProcessInfo.processInfo.arguments.contains("--test-mind-again") ? .now.addingTimeInterval(-400) : nil
    var settling: Bool { again != nil }
    static func reached(_ spent: Double, of usual: Double = 900) -> Double { spent / usual }
    static let here = false
    func prepare() { state = .preparing(.now, part: 1) }
    let jammed = false
    func wake() {}
    func sleep() {}
    func stop() { state = .waiting }
    func remove() { state = .waiting }
    func test() async { tested = "Works · 4.1 s a step" }
}
enum MindDownload { static let bytes = 2_633_581_821 }
enum MindReport { static func text() -> String { "MOBILE DIVE DEBUG REPORT" } }
enum MindLog { static func add(_ words: String) {}; static func woke() {} }
@MainActor final class CrashNotes { static let shared = CrashNotes(); func listen() {} }

/// The button in Control Center is not part of this target.
@MainActor enum ControlHost {
    static let setup = FlightModel(), live = FlightLive()
    static func press(_ target: CallDestination) async throws {}
    static func toggle() async throws -> Bool { false }
}

@MainActor final class FlightLive: ObservableObject {
    let account = OfflineAccount()
    let controls = CallControlSync(save: { _ in true }, reload: {}, requestIdleRead: { false }, idleWasRead: { true }, retry: {})
    @Published var phase: SoloPhase = .idle
    @Published var brain: Brain = PhoneMind.asked != nil ? .phone : .skydive
    func mindChanged() {}
    func standBy(_ open: Bool) {}
    func use(_ next: Brain) { brain = next }
    func connect(key: String) async -> String? { "OpenRouter didn’t accept that key." }
    @Published var signedIn = ProcessInfo.processInfo.arguments.contains("--test-signed-in")
    @Published var signingIn = false
    @Published var fault: FlightFault? = ProcessInfo.processInfo.arguments.contains("--test-error") ? .vpnLost : nil
    var report: String { FlightPath.sample(fault) }
    var status = ""
    var todo = [String](), todoNow = 0
    var level: Float = 0
    var events = 0
    var activeSeconds = 0
    var lastAnswer: String?
    @Published var ask: OwnerAsk?
    func allow(_ yes: Bool) { ask = nil; lastAnswer = yes ? "You said yes." : "You said no." }
    func reply(_ words: String) -> Bool { lastAnswer = "You wrote: " + words; objectWillChange.send(); return true }
    @Published var needsPairing=false
    private var didRepair=false
    private var didFail=false
    @Published var installedHere=false
    @Published var checked=false
    var checking=false
    @Published var readyForLogin=false
    @Published var supportStep:SupportStep = .idle
    // Frozen presentation states for the disposable simulator. The production
    // target does not include this file or any launch-argument handlers.
    init() {
        let args = ProcessInfo.processInfo.arguments
        // Each test starts from nothing, whatever ran before it.
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        // Whoever paired earlier has also picked between the VPN and a relay.
        if args.contains("--test-paired") { UserDefaults.standard.set(args.contains("--test-relay"), forKey: RelayRoute.onKey) }
        // Unfinished setup starts a check by itself.
        if args.contains("--test-not-found") { UserDefaults.standard.set(true, forKey: "flight.completedSetup") }
        guard let idx = args.firstIndex(of: "--test-preview"), args.indices.contains(idx + 1) else { return }
        let state = args[idx + 1]
        let completed = ["ready", "warming", "sharing", "shared", "listening", "question", "asking", "reply", "interrupted"].contains(state)
        // One code, and the way out that fits the phone, as a call shows it.
        let missing: [String: FlightFault] = ["fault-31-call": .notFound, "fault-31-restarted": .notFoundAfterRestart, "fault-31-vpn": .notFoundThroughVPN, "fault-31-offline": .notFoundOffline]
        if let same = missing[state] {
            UserDefaults.standard.set(true, forKey:"flight.completedSetup")
            fault = same
            frozen = true
            return
        }
        // Any entry of the catalogue, such as fault-31.
        if state.hasPrefix("fault-") {
            UserDefaults.standard.set(false, forKey:"flight.completedSetup")
            fault = FlightFault.all.first { state == "fault-\($0.code)" }
            precondition(fault != nil, "Unknown fault")
            if fault?.fix == .prepare { supportStep = .offer }
            frozen = true
            return
        }
        UserDefaults.standard.set(completed, forKey:"flight.completedSetup")
        switch state {
        case "guest", "paired", "ready": break
        case "warming":
            phase = .waking
            status = "Starting the local connection…"
        case "sharing": phase = .sharing
        case "shared":
            phase = .connecting
            todo = SharePanel.steps; todoNow = 2
        case "offline":
            phase = .waking; checking = true
            todo = ["Open Control Center and turn on **Airplane Mode**.", "Close Control Center and wait here.", "Turn Airplane Mode **off** again."]
        case "online":
            phase = .waking; checking = true
            todo = ["Turn off **Airplane Mode**, or join Wi-Fi. Without Wi-Fi, you’ll turn it on again in a moment."]
        case "listening", "question", "asking":
            if state == "question" { lastAnswer = "The 7:30 and 8:15 tables are both free. Which one should I book?" }
            if state == "asking" { ask = OwnerAsk(["title": "Send “Running ten minutes late” to Sam in Messages"]) }
            phase = .live
            activeSeconds = 24
            level = 0.58
            events = 3
        case "reply":
            lastAnswer = "83 × 17 is 1,411."
        case "interrupted":
            activeSeconds = 24
            fault = .vpnLost
        case "reconnect":
            needsPairing = true
            fault = .pairingRejected
        case "prepare": supportStep = .offer; frozen = true
        case "preparing", "signing", "installing", "verifying":
            phase = .waking
            checking = true
            switch state {
            case "signing": supportStep = .signing
            case "installing": supportStep = .installing
            case "verifying": supportStep = .verifying
            default: supportStep = .downloading(65)
            }
        case "finished", "connect":
            installedHere = true
            checked = true
            readyForLogin = true
        default: preconditionFailure("Unknown preview state")
        }
    }

    func pairingChanged(){if needsPairing {didRepair=true}; fault=nil; needsPairing=false;readyForLogin=false;checked=false;supportStep = .idle}
    /// A still of one failure stays as it is.
    private var frozen = false
    func checkConnection(){
        if frozen {return}
        fault=nil
        if !didRepair && ProcessInfo.processInfo.arguments.contains("--test-repair") {
            needsPairing=true;fault = .pairingRejected
        } else if !didFail && ProcessInfo.processInfo.arguments.contains("--test-not-found") {
            didFail=true;fault = .notFound
        } else if ProcessInfo.processInfo.arguments.contains("--test-missing"){
            // The real app carries on into the download by itself.
            supportStep = .offer
            prepareControls()
        }else{
            checked=true; readyForLogin=true
        }
    }
    func prepareControls(){
        precondition(phase == .idle && supportStep == .offer)
        if ProcessInfo.processInfo.arguments.contains("--test-progress") {
            phase = .waking;checking=true;supportStep = .downloading(65)
            return
        }
        fault=nil;installedHere=true; supportStep = .idle;checked=true;readyForLogin=true
    }
    func foreground() {}
    func locked() { stop() }
    func start() {
        precondition(signedIn && !signingIn && phase == .idle)
        phase = .sharing
    }
    func stop() { phase = .idle;checking=false;supportStep = .idle }
    func signIn(_ next: Brain? = nil) {
        precondition(!signedIn && !signingIn && phase == .idle)
        if let next { use(next) }
        signingIn = true
        account.browserURL = URL(string: "about:blank")
    }
    func cancelSignIn() { signingIn = false; account.browserURL = nil }
    func signOut() { signedIn = false }
    func dismissError() { fault = nil; checked = false }
    func clear() { lastAnswer = nil; checked = false; dismissError() }
}
