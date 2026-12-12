#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/updates.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cp Sources/Monitor/*/*.swift "$dir/"
sed -i '' -e '/^    private func observeLayout() {/a\
        Updates.layouts += 1
' -e '/^    private func observeMetrics() {/a\
        Updates.metrics += 1
' "$dir/Panel.swift"
test "$(grep -c 'Updates\.' "$dir/Panel.swift")" -eq 2
cat >> "$dir/MonitorStore.swift" <<'SWIFT'

extension MonitorStore {
    func simulate(_ i: Int, busy: UInt64) {
        if i == 1 { history.reset() }
        history.record(Ticks(user: busy, system: 0, idle: UInt64(i * 100) - busy, nice: 0), at: Double(i))
        memory = MemoryReading(total: 16 << 30, used: UInt64(10 << 30) + UInt64(i * 131072),
                               swap: 256 << 20, pressure: .normal)
    }
}
SWIFT
xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    "$dir"/*.swift Benchmarks/Updates.swift -o "$dir/Updates"
"$dir/Updates"
