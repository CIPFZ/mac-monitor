#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/accuracy.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
case "${1:-}" in
    --desktop) set -- -D DESKTOP_PROBE ;;
    "") set -- ;;
    *) echo "Usage: $0 [--desktop]" >&2; exit 2 ;;
esac
xcrun swiftc "$@" -O -swift-version 6 -parse-as-library -module-cache-path "$PWD/.build/ModuleCache" \
    -target "$(uname -m)-apple-macos14.0" Sources/Monitor/Metrics/*.swift Benchmarks/Accuracy.swift -o "$dir/Monitor"
if [[ $# == 0 ]]; then
    "$dir/Monitor"
    exit 0
fi
app="$dir/MonitorAccuracy.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Monitor.icns "$app/Contents/Resources/"
mv "$dir/Monitor" "$app/Contents/MacOS/"
plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
plutil -replace CFBundleIdentifier -string local.monitor.Accuracy "$plist"
plutil -replace CFBundleName -string MonitorAccuracy "$plist"
plutil -replace CFBundleDisplayName -string MonitorAccuracy "$plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
trap - EXIT
echo "$app"
