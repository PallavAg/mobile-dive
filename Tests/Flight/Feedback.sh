#!/bin/bash
# Real voice decisions and gesture delivery with no microphone, phone or provider.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-feedback.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp iOS/App/KeyboardLayouts.json "$work"
{
    sed '$d' Tests/Flight/Feedback.swift
    sed -n '/^    private func listen(/,/^    }$/p; /^    private func instantly(/,/^    }$/p; /^    private func deliver(/,/^    }$/p; /^    private func carryOut(/,/^    }$/p; /^    private struct Step /p; /^    private struct Outcome /p' iOS/App/RouterCall.swift
    echo '}'
    sed -n '/^@MainActor final class Gate {/,/^}$/p' iOS/App/RouterCall.swift
    sed -n '/^struct PilotInstructions {/,/^}$/p' iOS/App/PhoneSession.swift
} > "$work/Feedback.swift"
inputs=iOS/App
if [[ $(uname -s) == Linux ]]; then
    # Linux Foundation provides geometry but has no Keychain.
    inputs="$work"
    sed '/^import Security/d; /^enum LinkBox {/,/^}/d' iOS/App/Channel.swift > "$work/Channel.swift"
    sed '/^import CoreGraphics/d' iOS/App/PhoneMove.swift > "$work/PhoneMove.swift"
fi
swiftc -swift-version 5 -parse-as-library iOS/App/{CallStage,ControlRecovery,LaunchName,TypingLayout,FlightPolicy,OwnerAsk,OwnerWords,Direct,PhoneSetting,ScreenScope}.swift "$inputs"/{Channel,PhoneMove}.swift "$work/Feedback.swift" -o "$work/check"
"$work/check"
