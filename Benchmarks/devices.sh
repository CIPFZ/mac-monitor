#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/devices.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cp "${1:-Sources}"/Monitor/*/*.swift "$dir/"
store="$dir/MonitorStore.swift"
# Drive the real disk loop one tick at a time. Change only the test copy.
sed -i '' -e 's/try? await Task.sleep(for: .seconds(30), tolerance: .seconds(2))/await Devices.waitForTick()/' \
    -e 's/VolumeReader.read()/Devices.read()/' \
    -e 's/Preferences(defaults: preview ? nil : .standard)/Preferences(defaults: nil)/' \
    -e '/self.acceptVolumes(result)/i\
                Devices.accepted.append(result?.first?.name ?? (result == nil ? "failure" : "empty"))
' "$store"
test "$(grep -c 'Devices\.' "$store")" -eq 3
grep -q 'Preferences(defaults: nil)' "$store"
xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    "$dir"/*.swift Benchmarks/Devices.swift -o "$dir/Devices"
"$dir/Devices"
