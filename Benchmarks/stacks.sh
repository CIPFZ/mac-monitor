#!/bin/bash
# Run locally on the desktop. Only profile the temporary child started below.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
app=$(Benchmarks/build.sh --stacks)
folder=$(dirname "$app")
echo "Local stack output in $folder"
MallocStackLogging=lite "$app/Contents/MacOS/Monitor" >"$folder/probe.log" 2>&1 &
child=$!
trap 'if kill -0 "$child" 2>/dev/null; then kill "$child" 2>/dev/null || true; fi' EXIT
for phase in before settled; do
    marker="$folder/$phase.ready"
    for ((attempt=0; attempt<90; attempt++)); do
        if [[ -f "$marker" ]]; then break; fi
        if ! kill -0 "$child" 2>/dev/null; then break; fi
        sleep 1
    done
    if [[ ! -f "$marker" || "$(cat "$marker")" != "$child" ]] || ! kill -0 "$child" 2>/dev/null; then
        echo "Probe did not reach $phase. See $folder/probe.log" >&2
        exit 1
    fi
    /usr/bin/malloc_history "$child" -callTree -ignoreThreads -noContent >"$folder/$phase.txt"
    test -s "$folder/$phase.txt"
    touch "$folder/$phase.done"
done
wait "$child"
trap - EXIT
test -f "$folder/complete"
echo "Captured both checkpoints in $folder"
