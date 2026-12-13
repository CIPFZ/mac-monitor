#!/bin/bash
# Exercise the real packaging script in a disposable project, without replacing dist.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir=$(mktemp -d "$PWD/.build/package-test.XXXXXX")
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir"/{Scripts,Resources,.build,bin,dist}
cp Scripts/package.sh Scripts/check-icon.swift "$dir/Scripts/"
cp Resources/Info.plist Resources/Monitor.icns "$dir/Resources/"
cd "$dir"
# Use a small local Mach-O, never launch it. Always test with ad hoc signing.
export SIGN_IDENTITY=-
printf 'int main(void) {return 0;}\n' | xcrun clang -x c - -o bin/Monitor
cat > Scripts/swiftpm.sh <<'SWIFT'
#!/bin/bash
if [[ "$*" == *--show-bin-path* ]]; then echo "$PWD/bin"; fi
SWIFT
cat > bin/mv <<'MOVE'
#!/bin/bash
case "${FAIL_AT:-}:$2" in
    app:dist/Monitor.app|zip:dist/Monitor-macOS.zip)
        if [[ -f fault ]]; then exec /bin/mv "$@"; fi
        echo injected > "$PWD/fault"
        exit 1 ;;
esac
exec /bin/mv "$@"
MOVE
chmod +x Scripts/swiftpm.sh bin/mv
export PATH="$PWD/bin:$PATH"
package() {
    Scripts/package.sh > build.log 2>&1 || { cat build.log >&2; exit 1; }
}
reject() {
    if Scripts/package.sh > build.log 2>&1; then
        echo "Unexpected success: $1" >&2
        exit 1
    fi
}
compare_prior() {
    diff -qr prior.app dist/Monitor.app
    cmp prior.zip dist/Monitor-macOS.zip
    codesign --verify --strict dist/Monitor.app
}
export FAIL_AT=zip
reject first_zip
test -f fault && test ! -e dist/Monitor.app && test ! -e dist/Monitor-macOS.zip || exit 1
rm fault
unset FAIL_AT
package
ditto dist/Monitor.app prior.app
cp dist/Monitor-macOS.zip prior.zip
plutil -replace CFBundleVersion -string 9001 Resources/Info.plist
for step in app zip; do
    export FAIL_AT="$step"
    reject "$step"
    test -f fault
    rm fault
    compare_prior
    unset FAIL_AT
    echo "$step rollback OK"
done
mv dist/Monitor-macOS.zip old.zip
mkdir dist/Monitor-macOS.zip
reject zip_directory
rmdir dist/Monitor-macOS.zip
mv old.zip dist/Monitor-macOS.zip
compare_prior
mv dist/Monitor.app stored.app
ln -s ../stored.app dist/Monitor.app
reject linked_app
test -L dist/Monitor.app
unlink dist/Monitor.app
mv stored.app dist/Monitor.app
compare_prior
plutil -replace CFBundleIdentifier -string local.monitor.Unrelated dist/Monitor.app/Contents/Info.plist
reject unrelated_app
test "$(plutil -extract CFBundleIdentifier raw dist/Monitor.app/Contents/Info.plist)" = local.monitor.Unrelated
mv dist/Monitor.app other.app
ditto prior.app dist/Monitor.app
plutil -replace CFBundleIdentifier -string local.monitor.Wrong Resources/Info.plist
reject wrong_source
compare_prior
plutil -replace CFBundleIdentifier -string local.monitor.MenuMonitor Resources/Info.plist
plutil -replace CFBundleIconFile -string Wrong.icns Resources/Info.plist
reject wrong_icon
compare_prior
plutil -replace CFBundleIconFile -string Monitor.icns Resources/Info.plist
mv Resources/Monitor.icns original.icns
reject missing_icon
compare_prior
head -c 128 original.icns > Resources/Monitor.icns
reject truncated_icon
compare_prior
mv original.icns Resources/Monitor.icns
package
unzip -Z1 dist/Monitor-macOS.zip >entries.txt
if grep -Eq '(^|/)(\._[^/]*|__MACOSX)(/|$)' entries.txt; then
    echo "Unexpected filesystem metadata in release ZIP" >&2
    exit 1
fi
ditto -x -k dist/Monitor-macOS.zip extracted
diff -qr dist/Monitor.app extracted/Monitor.app
cmp Resources/Monitor.icns extracted/Monitor.app/Contents/Resources/Monitor.icns
test "$(plutil -extract CFBundleVersion raw dist/Monitor.app/Contents/Info.plist)" = 9001
echo "First build, rollback, invalid destinations and inputs, app icon and upgrade OK"
