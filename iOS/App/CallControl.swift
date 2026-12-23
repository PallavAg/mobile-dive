#if DIVE_CONTROLS || DIVE_CONTROL_EXTENSION
import AppIntents
import Foundation
import Security
import WidgetKit
#if os(iOS)
import ActivityKit
#endif

enum CallDestination: String, AppEnum {
    case start, stop
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Mobile Dive call" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.start: "Start a Call", .stop: "Stop Call"]
    }
}

#if DIVE_CONTROLS
/// The intent can run before Settings opens. Both use the same default.
enum ControlVPN {
    static let key = "flight.controlSwitchVPN"
    static let defaultValue = true

    static func maySwitch(in store: UserDefaults = .standard) -> Bool {
        store.object(forKey: key) as? Bool ?? defaultValue
    }
}
#endif

/// The widget supplies the button. Only the main app hosts the call, even
/// when iOS wakes it without bringing a window to the front.
struct DiveControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Mobile Dive"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static var supportedModes: IntentModes { .background }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Call") var target: CallDestination

    init() {}
    init(_ target: CallDestination) { self.target = target }

    @MainActor func perform() async throws -> some IntentResult {
        #if !DIVE_CONTROL_EXTENSION
        try await ControlHost.press(target)
        #endif
        return .result()
    }
}

#if os(iOS)
// This control starts the shared microphone and spoken replies together.
extension DiveControlIntent: AudioRecordingIntent, AudioPlaybackIntent, LiveActivityIntent {}

/// Nothing from the shared display or spoken conversation belongs on the
/// Lock Screen. The system can show only connection state and elapsed time.
struct DiveCallAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var connectedAt: Date?
    }
}

#if !DIVE_CONTROL_EXTENSION
@MainActor final class ControlActivity {
    private typealias Call = Activity<DiveCallAttributes>
    private var current: Call?
    private var observation: Task<Void, Never>?

    init() {
        // A killed process cannot finish its own Live Activity.
        for old in Call.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func begin(onDismiss: @escaping @MainActor () -> Void) throws {
        let content = ActivityContent<DiveCallAttributes.ContentState>(
            state: .init(connectedAt: nil), staleDate: Date().addingTimeInterval(90))
        let activity = try Call.request(attributes: DiveCallAttributes(), content: content, pushType: nil)
        current = activity
        observation = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled, self?.current?.id == activity.id else { return }
                if state == .dismissed || state == .ended {
                    onDismiss()
                    return
                }
            }
        }
    }

    func connected() {
        guard let current else { return }
        let now = Date()
        Task {
            await current.update(.init(state: .init(connectedAt: now), staleDate: nil))
        }
    }

    func end() async {
        observation?.cancel()
        observation = nil
        let closing = current
        current = nil
        await closing?.end(nil, dismissalPolicy: .immediate)
    }
}
#endif
#endif

/// The control's own Keychain group only holds the phase and its expiry.
/// It cannot read the app's credentials.
enum CallControl: String, Codable, Sendable {
    case idle, starting, live
    static let kind = "MobileDive.Call"

    private struct Snapshot: Codable {
        let phase: CallControl
        let time: Date
    }

    private static var key: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "DiveControlGroup") as? String,
              !group.isEmpty else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: kind, kSecAttrAccount as String: "phase",
                kSecAttrSynchronizable as String: false]
    }

    static func read() -> Self {
        guard var query = key else { return .idle }
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data, let status = try? JSONDecoder().decode(Snapshot.self, from: data),
              (0..<660).contains(-status.time.timeIntervalSinceNow) else { return .idle }
        return status.phase
    }

    #if !DIVE_CONTROL_EXTENSION
    func publish(refreshOnly: Bool = false) {
        guard let query = Self.key else { return }
        if self == .idle {
            SecItemDelete(query as CFDictionary)
        } else if let data = try? JSONEncoder().encode(Snapshot(phase: self, time: Date())) {
            let fields: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            if SecItemUpdate(query as CFDictionary, fields as CFDictionary) == errSecItemNotFound {
                SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil)
            }
        }
        if !refreshOnly { ControlCenter.shared.reloadControls(ofKind: Self.kind) }
    }
    #endif
}
#endif
