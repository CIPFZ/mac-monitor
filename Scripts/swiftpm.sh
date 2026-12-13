#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Swift Build can fail to publish manifest.json on a separate project volume.
# Keep build and --show-bin-path on the same per-checkout scratch directory.
if [[ -z "${SWIFTPM_BUILD_DIR:-}" ]]; then
    temp="$(getconf DARWIN_USER_TEMP_DIR)"
    if [[ "$(stat -f %d "$PWD")" != "$(stat -f %d "$temp")" ]]; then
        key="$(printf '%s' "$PWD" | shasum -a 256 | cut -c1-16)"
        export SWIFTPM_BUILD_DIR="${temp%/}/Monitor-SwiftPM-$key"
    fi
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
subcommand="$1"
shift
# Some Command Line Tools builds omit the bundled Testing plugin on incremental builds.
if [[ "$subcommand" == test ]]; then
    plugin="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
    if [[ -f "$plugin" ]]; then
        set -- -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
    fi
fi
exec xcrun swift "$subcommand" --disable-sandbox --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config" --security-path "$PWD/.build/security" "$@"
