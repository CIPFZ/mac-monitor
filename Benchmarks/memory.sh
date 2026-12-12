#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/memory.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
flags=()
case "$1" in
    A) cp "${2:?Provide the 0.7.1 Sources/Monitor directory}"/*/*.swift "$dir/"
       flags=(-D SWIFT_PANEL -D SWIFT_SETTINGS) ;;
    B) cp Sources/Monitor/*/*.swift "$dir/"
       cp Benchmarks/Alternatives/SwiftSettings.swift "$dir/Settings.swift"
       flags=(-D SWIFT_SETTINGS) ;;
    C) cp "${2:-Sources}"/Monitor/*/*.swift "$dir/"
       flags=(-D NATIVE_SETTINGS) ;;
    *) exit 2 ;;
esac
xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    "${flags[@]}" "$dir"/*.swift Benchmarks/Memory.swift -o "$dir/Memory"
echo "trial,stage,footprint_bytes,heap_bytes,rss_bytes"
for trial in 1 2 3; do
    "$dir/Memory" | awk -v t="$trial" 'NR > 1 { print t "," $0 }'
done
