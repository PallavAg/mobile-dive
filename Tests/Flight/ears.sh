#!/bin/bash
# Needs English speech recognition on this Mac, so it isn't
# part of make test: bash Tests/Flight/ears.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-ears.XXXXXX")
trap 'rm -r "$work"' EXIT
say -v Samantha -o "$work/said.wav" --file-format=WAVE --data-format=LEI16@16000 'Open Settings and turn on dark mode. [[slnc 1800]] Set a timer for five minutes.'
swiftc -parse-as-library -swift-version 5 iOS/App/{EarsTurn,RouterEars,FlightFault,FlightOpening}.swift Tests/Flight/EarsLive.swift -o "$work/ears"
"$work/ears" "$work/said.wav"
