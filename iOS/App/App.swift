import SwiftUI

@main struct FlightApp: App {
    @StateObject private var check = ControlHost.setup
    @StateObject private var live = ControlHost.live
    init() {
        CrashNotes.shared.listen()
        MindLog.woke()
    }
    @ViewBuilder private var root: some View {
        #if DEBUG
        if let kind = SelfCheck.requested { SelfCheckView(kind: kind, model: check, live: live) }
        else { LiveView(model: live, setup: check) }
        #else
        LiveView(model: live, setup: check)
        #endif
    }
    var body: some Scene {
        WindowGroup {
            root
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) {
                    _ in live.foreground()
                    TypingLayout.look()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    live.controls.publish()
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.protectedDataWillBecomeUnavailableNotification)
                ) { _ in
                    check.stop()
                    live.locked()
                }
        }
    }
}

private struct TouchPad: UIViewRepresentable {
    let model: FlightModel
    func makeUIView(context: Context) -> FlightTarget {
        let view = FlightTarget()
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Local touch target"
        view.accessibilityTraits = .image
        view.model = model
        model.target = view
        return view
    }
    func updateUIView(_ view: FlightTarget, context: Context) {
        model.target = view
        view.accessibilityValue = model.hit ? "Touch received" : "Waiting"
    }
}

struct FlightView: View {
    @ObservedObject var model: FlightModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    private var fault: FlightFault? { model.busy || model.pairing ? nil : model.fault }
    private var action: some View {
        Button(
            model.repairSuggested || model.fault?.fix == .pair
                ? "Pair again" : model.paired ? "Test one tap" : "Pair this iPhone"
        ) {
            if model.paired && !model.repairSuggested && model.fault?.fix != .pair { model.test() } else { model.pair() }
        }.buttonStyle(FlightButton())
    }
    var body: some View {
        GeometryReader { space in
            let diameter = max(92, min(150, space.size.height * (type.isAccessibilitySize ? 0.16 : 0.22)))
            let available = max(0, (space.size.height - diameter) / 2 - 8)
            VStack(spacing: 8) {
                ScrollView {
                    FlightTitle(
                        title: model.title.isEmpty ? (model.paired ? "Hands off" : "Pair this iPhone") : model.title,
                        words: model.info.isEmpty
                            ? (model.paired ? "Mobile Dive taps the circle below by itself." : "Pair first, then try one tap here.") : model.info
                    )
                    .padding(.top, 14).frame(maxWidth: 480).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: available)
                // All animation is below the target. Its bounds must be identical
                // between issuing the tap and receiving the UIKit event.
                ZStack {
                    Circle().stroke(FlightPalette.line, lineWidth: 1.5)
                    Circle().fill(model.hit ? FlightPalette.good : FlightPalette.ink).padding(model.armed ? 8 : 14)
                    Image(systemName: model.hit ? "checkmark" : "hand.tap")
                        .font(.system(size: diameter * 0.28, weight: .medium)).foregroundStyle(FlightPalette.ground)
                }
                .animation(reduced ? nil : .smooth(duration: 0.24), value: model.hit)
                .allowsHitTesting(false).accessibilityHidden(true).frame(width: diameter, height: diameter)
                .overlay { TouchPad(model: model) }
                // On a short screen the steps scroll and the button stays put.
                VStack(spacing: 10) {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let fault {
                                FaultSteps(fault: fault)
                                FaultDetailsButton(fault: fault, report: model.report)
                            } else if model.busy || model.pairing {
                                ProgressView()
                            }
                        }.padding(.top, 16).padding(.bottom, 8)
                            .frame(maxWidth: 480).frame(maxWidth: .infinity)
                    }.scrollBounceBehavior(.basedOnSize)
                        .defaultScrollAnchor(.bottom, for: .alignment)
                        .id(fault?.code)
                    Group {
                        if model.busy || model.pairing { Button("Cancel", action: model.stop).buttonStyle(FlightButton(.quiet)) }
                        else { action }
                    }
                    .frame(maxWidth: 480)
                    if fault == nil, !model.busy, !model.pairing {
                        Text(model.paired ? "Uses a local VPN, which may disconnect yours." : "The pairing stays on this iPhone.")
                            .font(.footnote).foregroundStyle(FlightPalette.detail).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 14).frame(height: available)
            }
            .padding(.horizontal, 22)
            .frame(width: space.size.width, height: space.size.height)
        }
        .foregroundStyle(FlightPalette.ink)
        .background { FlightPalette.ground.ignoresSafeArea() }.tint(FlightPalette.ink)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            model.leaving()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if model.busy { model.stop() }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: UIApplication.protectedDataWillBecomeUnavailableNotification)
        ) { _ in model.stop() }
    }
}

extension TypingLayout {
    /// The owner may have added a keyboard in Settings since the app was last in front.
    @MainActor static func look() {
        UserDefaults.standard.set(UITextInputMode.activeInputModes.compactMap(\.primaryLanguage), forKey: seen)
    }
}
