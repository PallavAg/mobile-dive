import SwiftUI
import UIKit

/// The AI on this iPhone, opened from Settings.
struct OnPhonePage: View {
    let close: () -> Void
    var body: some View {
        FlightPage(title: "Local", close: close) { MindSections() }
    }
}

/// Getting it ready, trying it and copying what it did.
struct MindSections: View {
    private let mind = PhoneMind.shared
    @State private var removing = false
    var body: some View {
        FlightSection(footer: footer) { status.padding(18) }
        if mind.state == .ready, !mind.settling {
            FlightSection(footer: "It always thinks when it gets stuck.") {
                Switch(title: "Think before every step", icon: "brain", on: Binding(get: { mind.thinks }, set: { mind.thinks = $0 }))
                Button { Task { await mind.test() } } label: {
                    FlightRow(title: "Test it", note: note, icon: "checkmark.circle") {
                        if mind.testing { ProgressView() }
                    }
                }
                .buttonStyle(RowButton()).disabled(mind.testing).accessibilityIdentifier("mind.test")
                Button { removing = true } label: { FlightRow(title: "Remove it", note: "Frees the storage", icon: "trash") {} }
                    .buttonStyle(RowButton()).disabled(mind.testing).accessibilityIdentifier("mind.remove")
                    .confirmationDialog("Remove the AI from this iPhone?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) { mind.remove() }
                    } message: { Text("To use it again, you download and set it up again.") }
            }
        }
        FlightSection(footer: "For fixing a problem. Each kind of step and any errors, without what you said or what was on screen. Only on your clipboard.") {
            CopyReport { MindReport.text() }
        }
    }
    private var note: LocalizedStringKey? {
        if mind.testing { return "One moment…" }
        return mind.tested.map { "\($0)" }
    }
    private var footer: LocalizedStringKey? {
        switch mind.state {
        case .preparing, .downloading: return mind.held ? "You can use other apps meanwhile. iOS shows the progress." : "Keep Mobile Dive open until it’s done."
        case .ready where mind.again != nil: return mind.held ? "You can use other apps meanwhile. Don’t restart this iPhone, or it starts over." : "Keep Mobile Dive open. Don’t restart this iPhone, or it starts over."
        default: break
        }
        return mind.state == .ready ? "Quick when you name what’s on screen. Slower than Skydive on bigger tasks, with more mistakes." : nil
    }
    @ViewBuilder private var status: some View {
        switch mind.state {
        case .ready where mind.mending != nil:
            working("Repairing the AI")
        case .ready where mind.again != nil:
            working("Setting up again")
        case .ready:
            Label { Text("Ready. Nothing leaves this iPhone.") } icon: { Image(systemName: "checkmark.circle.fill") }
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        case .downloading:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Downloading").font(.headline)
                    Spacer()
                    Button("Stop") { mind.stop() }.font(.subheadline.weight(.medium)).accessibilityIdentifier("mind.stop")
                }
                MindProgress()
            }
        case .preparing: working("Setting up")
        case .failed(let why): start(mind.jammed ? "The AI didn’t open" : "That didn’t work", why, mind.jammed ? "Set up again" : "Try again")
        case .waiting, .missing:
            if PhoneMind.here { start("Set it up once", "iOS fits the AI to this iPhone. It takes about \(PhoneMind.minutes) minutes.", "Set up") }
            else { start("Download it once", "\(PhoneMind.size) GB from GitHub, best on Wi-Fi. Then about \(PhoneMind.minutes) minutes of setup.", "Download") }
        }
    }
    private func working(_ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            MindProgress()
        }
    }
    private func start(_ title: LocalizedStringKey, _ words: String, _ button: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(verbatim: words).font(.subheadline).foregroundStyle(FlightPalette.detail)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button(button) { mind.prepare() }.buttonStyle(FlightButton()).accessibilityIdentifier("mind.prepare")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How far the download or the setup is, here and in the setup guide.
struct MindProgress: View {
    private let mind = PhoneMind.shared
    var body: some View {
        switch mind.state {
        case .downloading(let bytes):
            let all = Int64(MindDownload.bytes)
            bar(min(Double(bytes) / Double(all), 1), "\(PhoneMind.gigabytes(bytes)) of \(PhoneMind.size) GB")
        case .preparing(let since, _): clock(since, of: PhoneMind.usual)
        default:
            if let since = mind.mending { clock(since, of: PhoneMind.mend) } else if let since = mind.again { clock(since, of: PhoneMind.usual) }
        }
    }
    /// iOS doesn't say how far it is, so the time does.
    private func clock(_ since: Date, of usual: Double) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { clock in
            let spent = max(0, clock.date.timeIntervalSince(since)), minutes = usual < 300 ? 2 : PhoneMind.minutes
            bar(PhoneMind.reached(spent, of: usual), Duration.seconds(spent).formatted(.time(pattern: .minuteSecond))
                + (spent < Double(minutes * 60) ? " of about \(minutes) minutes" : ", longer than usual"))
        }
    }
    private func bar(_ value: Double, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: value).progressViewStyle(SetupTrack())
            Text(verbatim: words).font(.subheadline).foregroundStyle(FlightPalette.detail).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
extension PhoneMind {
    static func gigabytes(_ bytes: Int64) -> String { (Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(1))) }
    static var size: String { gigabytes(Int64(MindDownload.bytes)) }
}

/// The same report where setup failed, beside the way out.
struct CopyButton: View {
    @State private var copied = false
    var body: some View {
        Button(copied ? "Copied" : "Copy debug report") {
            UIPasteboard.general.string = MindReport.text()
            copied = true
        }
        .accessibilityIdentifier("flight.report")
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
        }
    }
}

/// One tap, the whole report.
struct CopyReport: View {
    let report: @MainActor () -> String
    @State private var copied = false
    var body: some View {
        Button {
            UIPasteboard.general.string = report()
            copied = true
        } label: {
            FlightRow(title: copied ? "Copied" : "Copy debug report", icon: copied ? "checkmark" : "doc.on.doc") {}
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("mind.copy")
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
        }
    }
}
