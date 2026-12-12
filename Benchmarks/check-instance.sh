#!/bin/bash
# Exercise the actual lock in separate processes without opening any UI.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/instance.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cat > "$dir/main.swift" <<'SWIFT'
import Foundation
import Darwin

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let lock = try InstanceLock(at: root.appendingPathComponent("instance.lock"))
let result = lock == nil ? "duplicate" : "owner"
try Data(result.utf8).write(to: root.appendingPathComponent("result-" + CommandLine.arguments[2]))
if lock != nil {
    let deadline = ProcessInfo.processInfo.systemUptime + 15
    while !FileManager.default.fileExists(atPath: root.appendingPathComponent("release").path) {
        if ProcessInfo.processInfo.systemUptime > deadline { exit(1) }
        usleep(20_000)
    }
    withExtendedLifetime(lock) { _exit(0) } // skip deinit to check kernel release
}
SWIFT
xcrun swiftc -O -swift-version 6 -module-cache-path "$PWD/.build/ModuleCache" \
    Sources/Monitor/InstanceLock.swift "$dir/main.swift" -o "$dir/Check"
pids=()
for i in {1..16}; do
    "$dir/Check" "$dir" "$i" &
    pids+=("$!")
done
for _ in {1..150}; do
    [[ $(find "$dir" -name 'result-*' | wc -l) -eq 16 ]] && break
    sleep 0.05
done
touch "$dir/release"
for pid in "${pids[@]}"; do wait "$pid"; done
test "$(grep -l '^owner$' "$dir"/result-* | wc -l)" -eq 1
test "$(grep -l '^duplicate$' "$dir"/result-* | wc -l)" -eq 15
"$dir/Check" "$dir" restart
grep -q '^owner$' "$dir/result-restart"
echo '16 concurrent attempts, 1 owner, 15 duplicates. Reacquired after _exit.'
