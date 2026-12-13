#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/memory.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
case "${1:-}" in
    ""|C) cp "${2:-Sources}"/Monitor/*/*.swift "$dir/" ;;
    *) echo "Usage: $0 [C [Sources]]" >&2; exit 2 ;;
esac
xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    "$dir"/*.swift Benchmarks/Memory.swift -o "$dir/Memory"
echo "trial,stage,footprint_bytes,heap_bytes,rss_bytes"
for trial in 1 2 3; do
    "$dir/Memory" | awk -v t="$trial" 'NR > 1 { print t "," $0 }'
done
