#!/bin/bash
set -euo pipefail
: "${GEMINI_API_KEY:?Set GEMINI_API_KEY first}"
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/mobile-dive-gemini.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Sends pictures of an invented phone to Google with your own key. Never part
# of make test. Prints numbers only.
grep -v '^extension SoloAudio' iOS/App/PhoneCall.swift | sed '/^extension PhoneSession/,$d' > "$work/PhoneCall.swift"
swiftc -swift-version 5 -parse-as-library \
    iOS/App/{LaunchName,Channel,Brain,SessionNotices,ScreenFrame,ScreenPatch,FlightPolicy,FlightOpening,FlightFault,OwnerAsk,PhoneMove,LiveVoice,GeminiFinder,GeminiWire,GeminiCall}.swift "$work/PhoneCall.swift" \
    Tests/Gemini/{Fixture,Phone,Live}.swift -o "$work/live"
"$work/live"
