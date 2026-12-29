#!/bin/bash
# Feed the actual transport and app protocols to swiftc without signing or linking.
set -euo pipefail
if [[ ${1:-} == --run ]]; then
    shift
    runner=(--sdk macosx swift)
else
    runner=(--sdk iphoneos swiftc -target arm64-apple-ios27.0 -typecheck)
fi
cd "$(dirname "$0")/../../iOS/App"
{
cat <<'SWIFT'
import Foundation
import CoreGraphics
class GlideAccount {}
class PhoneCapture {
    var latestFrame: CGImage?
    var lastFrameAt = 0.0
}
enum SessionStep {}
struct FlightFault {}
enum PhoneSetting { static let addresses = [String]() }
enum FlightPolicy { static func supports(_ input: Gesture) -> Bool { input.valid } }
SWIFT
sed '/extension SoloAudio/d; /extension PhoneSession/,$d' PhoneCall.swift
sed -n '/^enum Gesture:/,/^}/p' Channel.swift
sed -n '/^struct ControlNames:/,/^}/p' FlightPolicy.swift
cat OwnerAsk.swift LaunchName.swift ScreenFrame.swift ScreenPatch.swift
if [[ ${runner[1]} == macosx ]]; then
    sed '/^import UIKit/d' RemoteCall.swift
    cat ../../Tests/MCP/RemoteChecks.swift
else
    cat RemoteCall.swift
fi
} | "${@}" xcrun "${runner[@]}" -D DEBUG -D DIVE_MCP -
