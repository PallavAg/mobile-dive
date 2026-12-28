# Development

Use Xcode 27.3 with its iOS SDK, XcodeGen, Rust 1.95.0, Python 3 and a signing team supporting Network Extensions for the app and the route. For a first build on macOS from the repository root, run

```sh
rustup toolchain install 1.95.0
rustup target add --toolchain 1.95.0 aarch64-apple-ios
FLIGHT_FETCH_LOCKED=1 bash Tools/prepare.sh
open build/TestFlight/src/MobileDive.xcodeproj
```

The script checks the WebRTC 159 binary download against SHA-256, stages the vendored Rust sources with the pinned lockfile and generates a physical iPhone project. Later builds use the local crate cache. Edit iOS sources, then rerun preparation. Generated files are disposable. Internal Flight type names and existing storage keys remain for compatibility.

For an independent fork change the three identifiers in iOS/project.yml and the matching provider in iOS/App/RecoveryTunnel.swift. Adjust the archive assertions and tests. Use your own signing team. Do not share signing keys, tokens or pairing material.

The model for Local is neither in the repository nor in the app. The app downloads it from the [on-device-model-1](https://github.com/PallavAg/mobile-dive/releases/tag/on-device-model-1) release. Released parts never change, because installed apps check them. For a new model, put its files in one folder, run `Tools/pack-mind.py`, upload the parts to a new release, and change the version in `PhoneMind.swift` and the address in the script. `iOS/Mind/coreai-models.patch` holds our changes to Apple's model runner.

## Skydive calls

Both entry points prepare a local WebRTC offer while the share picker is open. The microphone track stays disabled. Candidate gathering waits for approval and the route; only `connect` sends the offer.

`ScreenBudget` coalesces ordinary capture changes over 250 ms. A new picture gets three quick retries. A quiet, still screen then needs only the 15-second keepalive. Speech, input and view changes can request an earlier update. An encoder retry alone never proves that a pending capture is current.

Reconnect history stays in memory for the call. Item edits invalidate the next offer, not pages already promised to the current connection.

## Adding a failure

Give it a new code in `FlightFault.swift`, a title of at most 38 characters, one or two sentences and the steps that fix it. Add the same code and title to `Docs/Troubleshooting.md`. Codes are never reused. `Tests/Flight/receipts.sh` checks both.

## Checks

- `make test` runs isolated input format, session continuity, control response, route and startup tests on macOS in about 20 seconds. Run it before every release. There is no hosted CI, because GitHub often had no free Mac and reported that as a failure.
- `make ui` splits the checks over two disposable iOS 27.2 simulators (`FLIGHT_SIMS=1` for one) and exports screenshots under build/TestFlight. It uses local service doubles and never signs in.
- `make extended` after preparation runs the remaining asset, application name, native preparation and native connection checks. Offline host tests require a populated Cargo cache.
- `bash Tests/Flight/run.sh --preview fault-31 fault-42` captures any failure screen by its code.
- Debug builds can check a paired iPhone from the command line. `-selfcheck link` measures the port lookup, a silent port, a replaced connection and the full port search. `-selfcheck check` runs Check connection. `-selfcheck tap` runs the one-tap test. `-selfcheck speed` times taps, scrolls, typing, lookups on a heavy web page, and one trip to the Home Screen and back. Results are numbers in `Documents/selfcheck.json`. Release builds don’t contain this code.

  ```sh
  xcrun devicectl device process launch --terminate-existing --device <device> <bundle id> -- -selfcheck link
  ```
- `bash Website/verify.sh` checks the static site. See [hosting](../Website/README.md).

## Release

Increment CURRENT_PROJECT_VERSION in iOS/project.yml, which all three targets share. Keep MARKETING_VERSION at 1.0 for this beta. Archive the MobileDive scheme with Release and a generic iOS destination. Run `python3 Tests/Flight/archive.py path/to/MobileDive.xcarchive`, export using App Store Connect signing with automatic build renumbering off, and verify the signatures of the app and both extensions. Preserve the camera purpose string for the linked WebRTC SDK even though the app does not request camera access.

Upload only with authorization. Check processing and the account holder’s export declaration before requesting external review. Describe the independent login, device control, local tunnel and developer support flow accurately. An accepted upload does not establish on-device behavior.
