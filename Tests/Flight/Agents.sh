#!/bin/bash
# The phone's connection and Tools/Agent, on this computer's loopback address. A
# stand-in takes the tasks. No phone, call, account or saved code is involved.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-agents.XXXXXXXX")
server=
trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null; rm -rf "$work"' EXIT
(cd Tools/Agent && cargo test --locked --quiet --target-dir ../../build/Agent && cargo build --locked --quiet --target-dir ../../build/Agent)
agent="$PWD/build/Agent/debug/dive-agent"
swiftc -swift-version 5 -parse-as-library iOS/App/{AgentTask,AgentLink}.swift Tests/Flight/Agents.swift -o "$work/phone"
mkdir "$work/home" "$work/other"
export DIVE_AGENT_HOME="$work/home"
port=$((20000 + RANDOM % 20000))
"$agent" serve --port "$port" >"$work/log" &
server=$!
for _ in $(seq 50); do [[ -S "$work/home/socket" ]] && break; sleep 0.1; done
"$agent" pair --print --address 127.0.0.1 --port "$port" >"$work/good"
DIVE_AGENT_HOME="$work/other" "$agent" pair --print --address 127.0.0.1 --port "$port" >"$work/bad"
"$work/phone" "$agent" "$work/good" "$work/bad"
[[ $(stat -f %Lp "$work/home/socket") == 600 ]]
