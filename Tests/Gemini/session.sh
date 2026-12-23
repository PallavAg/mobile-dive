#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/mobile-dive-gemini.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# The real call and socket against a server on this Mac. No key, no phone and
# nothing outside the loopback interface.
grep -v '^extension SoloAudio' iOS/App/PhoneCall.swift | sed '/^extension PhoneSession/,$d' > "$work/PhoneCall.swift"
swiftc -swift-version 5 -parse-as-library \
    iOS/App/{LaunchName,Channel,Brain,SessionNotices,ScreenFrame,ScreenPatch,FlightPolicy,FlightOpening,FlightFault,OwnerAsk,PhoneMove,LiveVoice,GeminiFinder,GeminiWire,GeminiCall}.swift "$work/PhoneCall.swift" \
    Tests/Gemini/{Fixture,Phone,Session}.swift -o "$work/session"
"$work/session"
