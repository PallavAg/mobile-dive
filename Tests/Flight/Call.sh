#!/bin/bash
# A whole call with a stand-in for Claude, the screen and the
# recognizer. Nothing goes online.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-call.XXXXXX")
trap 'rm -r "$work"' EXIT
cp iOS/App/KeyboardLayouts.json "$work/"
# The real call, with its connection answered by the test.
sed 's/let setup = URLSessionConfiguration.ephemeral/let setup = URLSessionConfiguration.ephemeral; setup.protocolClasses = [FakeClaude.self]/' iOS/App/RouterCall.swift >"$work/RouterCall.swift"
sed -e "/^extension SoloAudio/d" -e "/^extension PhoneSession/,/^}/d" iOS/App/PhoneCall.swift >"$work/PhoneCall.swift"
grep -q FakeClaude "$work/RouterCall.swift"
swiftc -swift-version 5 -parse-as-library iOS/App/{LaunchName,Channel,TypingLayout,FlightPolicy,PhoneMove,Brain,RouterSetup,RouterModels,ClaudeWire,RouterWire,LiveVoice,OwnerAsk,FlightOpening,FlightFault,ScreenPose,ScreenFrame,ScreenPatch,SessionNotices}.swift \
    "$work"/{RouterCall,PhoneCall}.swift Tests/Flight/Call.swift -o "$work/call"
"$work/call"
