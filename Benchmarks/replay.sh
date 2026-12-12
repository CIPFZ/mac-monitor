#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/replay.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cp Sources/Monitor/*/*.swift "$dir/"
sed -i '' -e '/sampling = Task {/a\
            Replay.samplers += 1\
            defer { Replay.samplers -= 1 }
' -e '/diskLoop = Task {/a\
            Replay.diskTimers += 1\
            defer { Replay.diskTimers -= 1 }
' -e '/diskRefresh = Task {/a\
            Replay.reads += 1\
            defer { Replay.reads -= 1 }
' "$dir/MonitorStore.swift"
test "$(grep -c 'Replay\..* += 1' "$dir/MonitorStore.swift")" -eq 3
xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    "$dir"/*.swift Benchmarks/Replay.swift -o "$dir/Replay"
"$dir/Replay"
