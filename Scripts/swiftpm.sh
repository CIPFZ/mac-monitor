#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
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
