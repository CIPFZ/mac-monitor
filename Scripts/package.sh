#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swiftpm.sh build -c release -debug-info-format none
bin="$(Scripts/swiftpm.sh build -c release --show-bin-path)"
mkdir -p dist
staging=$(mktemp -d "$PWD/.build/bundle.XXXXXX")
trap 'rm -rf "$staging"' EXIT
app="$staging/Monitor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Monitor" "$app/Contents/MacOS/Monitor"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$staging/Monitor-macOS.zip"
ditto -x -k "$staging/Monitor-macOS.zip" "$staging/unpacked"
codesign --verify --strict --verbose=2 "$staging/unpacked/Monitor.app"
cmp "$app/Contents/MacOS/Monitor" "$staging/unpacked/Monitor.app/Contents/MacOS/Monitor"
if [[ -e dist/Monitor.app ]]; then
    if [[ "$(plutil -extract CFBundleIdentifier raw "dist/Monitor.app/Contents/Info.plist")" != local.monitor.MenuMonitor ]]; then
        echo "dist/Monitor.app 不属于此项目，未覆盖。" >&2
        exit 1
    fi
    mv dist/Monitor.app "$staging/previous.app"
fi
mv "$app" dist/Monitor.app
mv "$staging/Monitor-macOS.zip" dist/
echo "$PWD/dist/Monitor.app"
