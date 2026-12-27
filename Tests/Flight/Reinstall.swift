import Foundation

// Stand-ins for the lock and the Keychain. No real item is ever touched.
enum UIApplication {
    struct App { var isProtectedDataAvailable = true }
    static var shared = App()
}
struct Refused: Error {}
var saved = Set<String>()
var refuses = false
func discard(_ item: String) throws {
    if refuses { throw Refused() }
    saved.remove(item)
}
enum PairStore { static func clear() throws { try discard("pairing") } }
struct SessionVault { func clear() throws { try discard("session") } }
enum RouterVault { static func clear() throws { try discard("key") } }

/// What a launch leaves in the Keychain after the app was deleted or updated.
@main struct ReinstallChecks {
    @MainActor static func main() throws {
        let all: Set<String> = ["pairing", "session", "key"]
        let files = FileManager.default, suite = "reinstall-test-" + UUID().uuidString
        let home = files.temporaryDirectory.appending(path: suite)
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? files.removeItem(at: home)
            defaults.removePersistentDomain(forName: suite)
        }
        func again() { FirstLaunch.settle(library: home, documents: home, store: defaults) }
        func launch() { FirstLaunch.settled = false; again() }
        // Files and settings go with the app. The Keychain stays.
        func reinstall() throws {
            try? files.removeItem(at: home)
            try files.createDirectory(at: home, withIntermediateDirectories: true)
            defaults.removePersistentDomain(forName: suite)
            saved = all
        }

        try reinstall()
        launch()
        precondition(saved.isEmpty)
        // What this install saves itself stays, also after a restart.
        saved = all
        again()
        precondition(saved == all)
        launch()
        precondition(saved == all)

        // An update keeps everything, with setup finished, opened again or only paired.
        for finished in [true, false] {
            try reinstall()
            defaults.set(finished, forKey: "flight.completedSetup")
            launch()
            precondition(saved == all)
            defaults.removeObject(forKey: "flight.completedSetup")
            launch()
            precondition(saved == all)
        }
        try reinstall()
        files.createFile(atPath: home.appending(path: "flight-check.json").path, contents: nil)
        launch()
        precondition(saved == all)

        // Nothing is judged on a locked phone. Unlocking it is enough.
        try reinstall()
        UIApplication.shared.isProtectedDataAvailable = false
        launch()
        precondition(saved == all && !FirstLaunch.settled)
        UIApplication.shared.isProtectedDataAvailable = true
        again()
        precondition(saved.isEmpty)

        // A Keychain that refuses is asked again.
        try reinstall()
        refuses = true
        launch()
        precondition(saved == all && !FirstLaunch.settled)
        refuses = false
        again()
        precondition(saved.isEmpty)

        // Without room for the note, a new sign-in still outlasts this process.
        try reinstall()
        try files.removeItem(at: home)
        launch()
        precondition(saved.isEmpty)
        saved = all
        again()
        precondition(saved == all)
        print("PASS reinstall")
    }
}
