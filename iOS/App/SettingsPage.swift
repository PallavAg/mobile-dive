import AVFAudio
import SwiftUI
import UserNotifications

/// What to do once the page has closed. Setup needs the screen to itself.
enum SettingsStep { case signIn, router, pair, test, check, guide, forget }

/// How answers sound. Kept on this phone.
enum SpeechChoice {
    static let speaks = "flight.speaks", better = "flight.betterVoice", listens = "flight.listensWhileSpeaking"
    static var aloud: Bool { UserDefaults.standard.bool(forKey: speaks) }
    /// The microphone stays open while Mobile Dive speaks.
    static var open: Bool { UserDefaults.standard.object(forKey: listens) as? Bool ?? true }
}

struct SettingsPage: View {
    let paired: Bool
    let signedIn: Bool
    let canSignIn: Bool
    let brain: Brain
    let use: (Brain) -> Void
    let go: (SettingsStep) -> Void
    let signOut: () -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var scene
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var alerts: UNAuthorizationStatus?
    @State private var leaving = false
    @AppStorage(SpeechChoice.speaks) private var speaks = false
    @AppStorage(SpeechChoice.listens) private var listens = true
    /// iOS hasn't asked yet, or hasn't said.
    private var unknown: Bool { alerts == nil || alerts == .notDetermined }
    private var muted: Bool { microphone == .denied }
    private var silent: Bool { !unknown && alerts != .authorized }

    var body: some View {
        FlightPage(title: "Settings", large: true, close: close) {
            // Only what still needs the owner. Usually nothing.
            if !paired || !signedIn || muted || silent {
                FlightSection(title: "To do") {
                    if !paired { Fix(title: "Pair this iPhone", icon: "iphone", id: "settings.pair") { go(.pair) } }
                    if !signedIn { Fix(title: "\(brain.missing)", icon: brain == .phone ? "iphone" : "person", id: "account") { go(canSignIn ? .signIn : paired ? .guide : .pair) } }
                    if muted { Fix(title: "Turn on the microphone", icon: "mic", leaves: true, id: "settings.mic", action: AppSettings.open) }
                    if silent {
                        Fix(title: "Turn on notifications", note: "So \(brain.name) can ask you things", icon: "bell", leaves: true, id: "notifications",
                            action: AppSettings.notifications)
                    }
                }
            }
            FlightSection {
                NavigationLink { YourAIPage(brain: brain, use: use) } label: {
                    FlightRow(title: "Your AI", icon: "sparkles") { RowArrow(value: "\(brain.title)") }
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("settings.brain")
                NavigationLink { ConnectionPage(paired: paired, go: go) } label: { FlightRow(title: "Connection", icon: "antenna.radiowaves.left.and.right") { RowArrow(value: paired ? "Paired" : nil) } }
                    .buttonStyle(RowButton()).accessibilityIdentifier("settings.connection")
                NavigationLink { AgentsPage() } label: { FlightRow(title: "Agents", icon: "robot") { RowArrow() } }
                    .buttonStyle(RowButton()).accessibilityIdentifier("settings.agents")
                KeyboardChoice()
                Switch(title: "Speak replies", icon: "speaker.wave.2", on: $speaks).accessibilityIdentifier("flight.speak")
                if speaks { Switch(title: "Listen while speaking", icon: "ear", on: $listens) }
            }
            .task(id: speaks) { if speaks { BetterVoice.shared.get() } }
            FlightSection(title: "Start from any app") {
                ForEach(StartWay.allCases) { way in
                    NavigationLink { StartWayPage(way: way) } label: { FlightRow(title: way.name, icon: way.icon) { RowArrow() } }
                        .buttonStyle(RowButton()).accessibilityIdentifier("flight.start." + way.rawValue)
                }
            }
            FlightSection(title: "Help") {
                Outside(title: "Fix a problem", icon: "wrench.and.screwdriver", link: FlightFault.guide)
            }
            FlightSection(title: "About") {
                Outside(title: "Privacy", icon: "hand.raised", link: URL(string: "https://skydiveios.com/privacy")!)
                Outside(title: "GitHub", icon: "chevron.left.forwardslash.chevron.right", link: URL(string: "https://github.com/PallavAg/mobile-dive")!)
                Outside(title: "@pallavmac on X", icon: "at", link: Maker.x)
                Outside(title: "Buy me a coffee", icon: "cup.and.saucer", link: Maker.coffee)
            }
            if signedIn, brain != .phone {
                FlightSection {
                    Button { leaving = true } label: { FlightRow(title: "Sign out of \(brain.account)", icon: "rectangle.portrait.and.arrow.right") }
                        .buttonStyle(RowButton()).accessibilityIdentifier("flight.logout")
                        .confirmationDialog("Sign out of Mobile Dive?", isPresented: $leaving, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive, action: signOut)
                        }
                }
            }
            Text("Mobile Dive \(Bundle.main.version)\nAn independent app").font(.footnote).foregroundStyle(FlightPalette.detail).lineSpacing(3)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).textSelection(.enabled)
        }
        .task(id: scene) {
            guard scene == .active else { return }
            microphone = AVAudioApplication.shared.recordPermission
            alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }
}

/// Something the owner still has to do, one tap away.
private struct Fix: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    let icon: String
    var leaves = false
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { FlightRow(title: title, note: note, icon: icon) { RowArrow(leaves: leaves) } }
            .buttonStyle(RowButton()).accessibilityIdentifier("flight." + id)
    }
}

/// The link between Mobile Dive and this iPhone, and what to try when it fails.
struct ConnectionPage: View {
    let paired: Bool
    let go: (SettingsStep) -> Void
    @State private var removing = false
    @AppStorage(ControlVPN.key) private var switchVPN = ControlVPN.defaultValue
    @AppStorage(RelayRoute.onKey) private var relay = false
    @AppStorage(Computer.key) private var computers = Data()
    var body: some View {
        ChoicePage(title: "Connection") {
            FlightSection(footer: paired && !relay ? "Checks use a local VPN, which may disconnect yours." : nil) {
                if paired {
                    step("Check connection", "checkmark.circle", id: "check", .check)
                    step("Test one tap", "hand.tap", id: "test", .test)
                }
                step("Setup guide", "list.number", id: "guide", .guide)
            }
            FlightSection(footer: "A computer that connects back to this iPhone, so no VPN is needed on it. Both need to reach each other.\(RelayComputers.hint(computers))") {
                Switch(title: "Use a relay", icon: "point.3.connected.trianglepath.dotted", on: $relay)
                if relay { RelayComputers() }
            }
            if !relay {
                FlightSection(footer: "For calls that start outside the app. Off, they fail while another VPN is on.") {
                    Switch(title: "Replace another VPN", icon: "network", on: $switchVPN)
                }
            }
            if paired {
                FlightSection(footer: "Pair again if iOS stops accepting this iPhone.") {
                    step("Pair again", "link", id: "settings.repair", .pair)
                    Button { removing = true } label: { FlightRow(title: "Remove pairing", icon: "trash").foregroundStyle(FlightPalette.stop) }
                        .buttonStyle(RowButton()).accessibilityIdentifier("flight.forget")
                        .confirmationDialog("Remove the pairing and local VPN?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove pairing", role: .destructive) { go(.forget) }
                        } message: {
                            Text("Skydive can’t control this iPhone until you pair again.")
                        }
                }
            }
        }
    }
    private func step(_ title: LocalizedStringKey, _ icon: String, id: String, _ step: SettingsStep) -> some View {
        Button { go(step) } label: { FlightRow(title: title, icon: icon) { RowArrow() } }
            .buttonStyle(RowButton()).accessibilityIdentifier("flight." + id)
    }
}

/// The computers that can be a relay, in Settings and during setup.
struct RelayComputers: View {
    /// Only when there is an order.
    static func hint(_ saved: Data) -> String {
        Computer.list(saved).filter { !$0.relays.isEmpty }.count > 1 ? " Mobile Dive tries them from the top. Hold and drag one to change the order." : ""
    }
    @AppStorage(Computer.key) private var saved = Data()
    @State private var typed = ""
    @State private var wrong = false
    private var new: Computer? { Computer(typed: typed) }
    var body: some View {
        let list = Computer.list(saved).filter { $0.relay != nil }
        if !list.isEmpty {
            VStack(spacing: 0) {
                ForEach(list) { one in
                    NavigationLink { ComputerPage(id: one.id) } label: {
                        FlightRow(title: "\(one.shown)", note: one.relays.isEmpty ? "Not used" : nil, icon: "desktopcomputer") { RowArrow() }
                    }
                    .buttonStyle(RowButton()).accessibilityIdentifier("relay.computer")
                    .overlay(alignment: .top) {
                        if one != list[0] { Rectangle().fill(FlightPalette.line).frame(height: 0.7).padding(.leading, 54) }
                    }
                }
                .reorderable()
            }
            .reorderContainer(for: Computer.self, isEnabled: list.count > 1) { move in
                var place: UUID?
                if case .before(let id) = move.destination.position { place = id }
                saved = Computer.data(Computer.moving(move.sources, before: place, in: Computer.list(saved)))
            }
        }
        Button(action: paste) {
            FlightRow(title: "Paste code", note: wrong ? "That isn’t a code for a relay. Copy it again with dive pair." : "From dive pair on the computer", icon: "doc.on.clipboard")
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("relay.paste")
        HStack(spacing: 12) {
            TextField("Or type its name or address", text: $typed)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).submitLabel(.done).onSubmit(add)
                .accessibilityLabel("Relay address").accessibilityIdentifier("relay.address")
            if !typed.isEmpty {
                Button("Add", action: add).fontWeight(.medium).disabled(new == nil).accessibilityIdentifier("relay.add")
            }
        }
        .padding(.leading, 54).padding(.trailing, 18).frame(minHeight: 54)
    }
    private func add() {
        guard let new else { return }
        saved = Computer.data(Computer.adding(new, to: Computer.list(saved))); typed = ""
    }
    private func paste() {
        guard let text = UIPasteboard.general.string, AgentVault.take(text, forAgents: false) else { wrong = true; return }
        // With agents in it, it also opens a way in.
        if AgentCode.secret(in: text) != nil { UIPasteboard.general.items = [] }
        wrong = false
    }
}

/// One computer, wherever it is used.
struct ComputerPage: View {
    let id: UUID
    @AppStorage(Computer.key) private var saved = Data()
    @AppStorage(AgentVault.key) private var chosen = ""
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    var body: some View {
        let list = Computer.list(saved)
        ChoicePage(title: "Computer") {
            if let one = list.first(where: { $0.id == id }) {
                FlightSection(title: one.name.isEmpty ? nil : "\(one.name)", footer: one.hosts.count > 1 ? "Mobile Dive tries these in order." : nil, inset: 18) {
                    ForEach(one.hosts, id: \.self) { host in
                        FlightRow(title: "\(host)").textSelection(.enabled)
                    }
                }
                FlightSection(footer: one.agent == nil ? nil : "One computer at a time can give tasks.") {
                    if one.relay != nil {
                        Switch(title: "Use as a relay", icon: "point.3.connected.trianglepath.dotted", on: Binding { one.relayOff != true } set: { on in
                            save(list.map { $0.id == id ? $0.relaying(on) : $0 })
                        }).accessibilityIdentifier("computer.relay")
                    }
                    if one.agent != nil {
                        Switch(title: "Take tasks from it", icon: "checklist", on: Binding { chosen == id.uuidString } set: { AgentVault.choose($0 ? id : nil) })
                            .accessibilityIdentifier("computer.agents")
                    }
                }
                FlightSection {
                    Button { removing = true } label: { FlightRow(title: "Remove", icon: "trash").foregroundStyle(FlightPalette.stop) }
                        .buttonStyle(RowButton()).accessibilityIdentifier("computer.remove")
                        .confirmationDialog("Remove this computer?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { dismiss(); AgentVault.remove(id) }
                        } message: {
                            Text(one.relay != nil && one.agent != nil ? "This removes it as a relay and for agents. To use it again, paste its code." : "To use it again, paste its code or type its address.")
                        }
                }
            }
        }
    }
    private func save(_ list: [Computer]) { saved = Computer.data(list) }
}

private struct KeyboardChoice: View {
    @AppStorage(TypingLayout.preference) private var selected = TypingLayout.defaultID
    var body: some View {
        NavigationLink { KeyboardPage(selected: $selected) } label: {
            FlightRow(title: "Keyboard", icon: "keyboard") { RowArrow(value: LocalizedStringKey(TypingLayout.selected(selected).name)) }
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("flight.keyboard")
    }
}

struct KeyboardPage: View {
    @Binding var selected: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    private var found: [TypingLayout] {
        TypingLayout.layouts.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.id.hasPrefix(query.lowercased()) }
    }
    var body: some View {
        List {
            if query.isEmpty {
                Section { choice(.screen) } footer: { Text("Taps the keys you see. Slower, but works in any language.") }
            }
            Section("Match your iPhone’s keyboard") { ForEach(found) { choice($0) } }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).background { FlightPalette.ground.ignoresSafeArea() }
        .navigationTitle("Keyboard").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find a layout")
    }
    private func choice(_ layout: TypingLayout) -> some View {
        Button {
            selected = layout.id
            dismiss()
        } label: {
            HStack {
                Text(verbatim: layout.name)
                Spacer()
                if layout.id == selected { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(FlightPalette.surface).listRowSeparatorTint(FlightPalette.line)
        .accessibilityAddTraits(layout.id == selected ? .isSelected : [])
    }
}

struct Switch: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    var icon: String?
    @Binding var on: Bool
    var body: some View {
        FlightRow(title: title, note: note, icon: icon) {
            Toggle(title, isOn: $on).labelsHidden().tint(FlightPalette.good)
        }
    }
}

private struct Outside: View {
    let title: LocalizedStringKey
    let icon: String
    let link: URL
    var body: some View {
        Link(destination: link) { FlightRow(title: title, icon: icon) { RowArrow(leaves: true) } }.buttonStyle(RowButton())
    }
}

private extension Bundle {
    var version: String {
        let read = { (key: String) in self.object(forInfoDictionaryKey: key) as? String ?? "" }
        return "\(read("CFBundleShortVersionString")) (\(read("CFBundleVersion")))"
    }
}
