import AppIntents
import Foundation

@MainActor enum ControlHost {
    static var presses=[CallDestination]()
    static func press(_ target:CallDestination) async throws { presses.append(target) }
}

/// Dispatch the same actions as WidgetKit without opening a call or
/// querying any real account, device, or shared Keychain state.
@main struct CallControlChecks {
    @MainActor static func main() async throws {
        let requests = CallRequest.shared
        let suite = "control-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(ControlVPN.maySwitch(in: defaults))
        precondition(defaults.object(forKey: ControlVPN.key) == nil)
        defaults.set(false,forKey: ControlVPN.key)
        precondition(!ControlVPN.maySwitch(in: UserDefaults(suiteName: suite)!))
        defaults.set(true,forKey: ControlVPN.key)
        precondition(ControlVPN.maySwitch(in: defaults))
        precondition(requests.take() == nil)
        precondition(DiveControlIntent.supportedModes == .background)
        precondition(DiveControlIntent.allowedExecutionTargets == .main)
        _ = try await DiveControlIntent(.start).perform()
        _ = try await DiveControlIntent(.stop).perform()
        _ = try await DiveControlIntent(.stop).perform()
        precondition(ControlHost.presses == [.start,.stop,.stop] && requests.take() == nil)
        requests.ask(.start)
        precondition(requests.take() == .start && requests.take() == nil)
        _ = try await StartSkydive().perform()
        precondition(requests.take() == .toggle && requests.take() == nil)
        var gate=ControlFrontGate()
        let own=ProcessInfo.processInfo.processIdentifier
        let one:Int32=own == 17 ? 21:17, two:Int32=own == 18 ? 22:18
        for invalid:Int32? in [nil,0,-1,own] {
            precondition(gate.sample(invalid,at:0) == nil && gate.sample(invalid,at:1) == nil)
        }
        precondition(gate.sample(one,at:2) == nil)
        precondition(gate.sample(two,at:2.4) == nil)
        precondition(gate.sample(nil,at:2.7) == nil)
        precondition(gate.sample(two,at:3) == nil)
        precondition(gate.sample(two,at:3.2) == nil)
        precondition(gate.sample(two,at:3.3) == two)
        precondition(gate.sample(two,at:3.4) == two)
        precondition(gate.sample(two,at:3.8) == nil) // Signaling stopped producing timely samples.
        precondition(gate.sample(one,at:4) == nil)
        precondition(gate.sample(one,at:4.1) == nil)
        precondition(gate.sample(one,at:4.2) == nil)
        precondition(gate.sample(one,at:4.3) == one)
        precondition(gate.sample(own,at:4.31) == nil)
        precondition(gate.sample(one,at:4.32) == nil)
        print("PASS background button, explicit stop, original shortcut and stable foreground")
    }
}
