#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-policy.XXXXXX")
trap 'rm -r "$work"' EXIT
cp iOS/App/KeyboardLayouts.json "$work/"
swiftc -parse-as-library iOS/App/{LaunchName,Channel,PilotAction,TypingLayout,FlightPolicy,OwnerWords,PhoneSetting,Direct,PhoneMove}.swift Tests/Flight/Policy.swift -o "$work/check"
"$work/check"
swiftc -parse-as-library iOS/App/{LaunchName,Channel,TypingLayout,FlightPolicy,OwnerWords,PhoneSetting,Direct,PhoneMove,RouterSetup,RouterModels,MindStep,MindList,ScreenRead,CallStage}.swift Tests/Flight/Moves.swift -o "$work/moves"
"$work/moves"
sed -n '/^enum SoloPhase /p' iOS/App/Consent.swift > "$work/Phase.swift"
swiftc -swift-version 5 -parse-as-library \
    iOS/App/{StartAction,CallControl,CallStage,StartGate}.swift "$work/Phase.swift" Tests/Flight/Control.swift -o "$work/controls"
"$work/controls"
swiftc -swift-version 5 -parse-as-library \
    iOS/App/AirplaneStep.swift "$work/Phase.swift" Tests/Flight/Steps.swift -o "$work/steps"
"$work/steps"
# Build 23 crashed on every notification tap. The async form of this callback
# finishes off the main thread, and iOS ends an app that does that.
if grep -A2 'didReceive response' iOS/App/SessionNotices.swift | grep -q async; then
    echo 'Answer notification taps with a completion handler on the main thread' >&2; exit 1
fi
# Any app or website can write the clipboard. A key from there is shown to its
# owner first, and only their yes saves it.
if sed -n '/func add()/,/^    }$/p' iOS/App/RouterPage.swift | grep -Eq 'paste\(|save\(' ||
    ! grep -q 'Button("Use this key") { save(key) }' iOS/App/RouterPage.swift; then
    echo 'Show a copied OpenRouter key to its owner before saving it' >&2; exit 1
fi
