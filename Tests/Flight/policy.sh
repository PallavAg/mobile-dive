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
# The log of the AI on this phone gets copied and sent. What was said, typed or
# on the screen goes in only through MindLog.size.
if grep -nE '(note|over|MindLog\.add)\(.*(“|front: \\\(|\\\((words|scrap\.words|guess|whole|question|keys|sum\.keys|item\.text|flipped|steps\[0\]\.arguments|step\.arguments|trail\.words|answer\.text)\))' \
    iOS/App/{RouterCall,PhoneEars,FlightLive}.swift | grep -v 'if here == nil'; then
    echo 'Log only the length of what was said, typed or on the screen' >&2; exit 1
fi
