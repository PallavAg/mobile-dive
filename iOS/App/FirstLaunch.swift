import Foundation
import UIKit

/// Deleting the app removes its files, but iOS keeps what it saved in the
/// Keychain. Without a note from this install, a saved sign-in, key or pairing
/// belongs to an earlier one, whose owner may not be holding the phone now.
@MainActor enum FirstLaunch {
    /// Judged once per process. A note that couldn't be written must not cost
    /// the owner a sign-in they made since.
    static var settled = false

    /// Runs before anything reads those items. Nobody can read them on a locked
    /// phone, so there it waits for the next call.
    static func settle(library: URL = .libraryDirectory, documents: URL = .documentsDirectory, store: UserDefaults = .standard) {
        guard !settled, UIApplication.shared.isProtectedDataAvailable else { return }
        let files = FileManager.default, note = library.appending(path: "first-launch").path
        if !files.fileExists(atPath: note) {
            // An update from a build without the note. Pairing comes before any
            // sign-in and leaves this file.
            let updated = store.object(forKey: "flight.completedSetup") != nil
                || files.fileExists(atPath: documents.appending(path: "flight-check.json").path)
            if !updated {
                let clears: [() throws -> Void] = [PairStore.clear, SessionVault().clear, RouterVault.clear]
                // One that fails doesn't keep the others. The next call tries again.
                guard clears.filter({ (try? $0()) == nil }).isEmpty else { return }
            }
            files.createFile(atPath: note, contents: nil)
        }
        settled = true
    }
}
