#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swiftpm.sh build -c release -debug-info-format none
bin="$(Scripts/swiftpm.sh build -c release --show-bin-path)"
mkdir -p dist
# Stage on the destination volume so each rename stays on one filesystem.
staging=$(mktemp -d "$PWD/dist/.bundle.XXXXXX")
publishing=false
cleanup() {
    # The ZIP is renamed last. Until then the old ZIP is still in place.
    if [[ "$publishing" == true && -e "$staging/Monitor-macOS.zip" ]]; then
        if [[ ! -e "$app" && -d dist/Monitor.app ]]; then
            mv dist/Monitor.app "$app" || return 1
        fi
        if [[ -d "$staging/previous.app" ]]; then
            mv "$staging/previous.app" dist/Monitor.app || return 1
        fi
    fi
    rm -rf "$staging"
}
trap 'cleanup || echo "回退未完成，请检查 $staging" >&2' EXIT
app="$staging/Monitor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Monitor" "$app/Contents/MacOS/Monitor"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/Monitor.icns "$app/Contents/Resources/Monitor.icns"
plutil -lint "$app/Contents/Info.plist"
if [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != local.monitor.MenuMonitor ||
      "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" != Monitor ]]; then
    echo "应用标识或可执行文件名不匹配，未发布。" >&2
    exit 1
fi
xcrun swift -module-cache-path "$PWD/.build/ModuleCache" Scripts/check-icon.swift "$app"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
# Keep the signed files without local AppleDouble metadata in the archive.
ditto -c -k --norsrc --noextattr --keepParent "$app" "$staging/Monitor-macOS.zip"
ditto -x -k "$staging/Monitor-macOS.zip" "$staging/unpacked"
codesign --verify --strict --verbose=2 "$staging/unpacked/Monitor.app"
cmp "$app/Contents/MacOS/Monitor" "$staging/unpacked/Monitor.app/Contents/MacOS/Monitor"
cmp "$app/Contents/Info.plist" "$staging/unpacked/Monitor.app/Contents/Info.plist"
cmp "$app/Contents/Resources/Monitor.icns" "$staging/unpacked/Monitor.app/Contents/Resources/Monitor.icns"
if [[ -L dist/Monitor.app || -L dist/Monitor-macOS.zip ||
      ( -e dist/Monitor-macOS.zip && ! -f dist/Monitor-macOS.zip ) ]]; then
    echo "输出位置存在链接或 ZIP 路径不是普通文件，未覆盖。" >&2
    exit 1
fi
if [[ -e dist/Monitor.app &&
      "$(plutil -extract CFBundleIdentifier raw "dist/Monitor.app/Contents/Info.plist")" != local.monitor.MenuMonitor ]]; then
    echo "dist/Monitor.app 不属于此项目，未覆盖。" >&2
    exit 1
fi
publishing=true
if [[ -e dist/Monitor.app ]]; then
    mv dist/Monitor.app "$staging/previous.app"
fi
mv "$app" dist/Monitor.app
mv "$staging/Monitor-macOS.zip" dist/Monitor-macOS.zip
echo "$PWD/dist/Monitor.app"
