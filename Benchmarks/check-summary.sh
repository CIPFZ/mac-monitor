#!/bin/bash
# Validate both the pre-audit CSV and the expanded VM format against saved traces.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir=$(mktemp -d "$PWD/.build/summary.XXXXXX")
trap 'rm -rf "$dir"' EXIT
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Summarize.swift -o "$dir/Summarize"
for version in 0.7.1 0.8.0; do
    for kind in prior repeat; do
        file="Benchmarks/results/audit/$kind-$version"
        "$dir/Summarize" "$file.csv" > "$dir/result"
        diff -u "$file-summary.csv" "$dir/result"
    done
done
file=Benchmarks/results/audit/repeat-0.8.0.csv
expect_invalid() {
    if "$dir/Summarize" "$dir/invalid" > /dev/null 2>&1; then
        echo "Unexpected success for $1" >&2
        exit 1
    fi
}
sed '$d' "$file" > "$dir/invalid"
expect_invalid incomplete
awk -F, 'BEGIN {OFS=","} NR==3 {$13=1} {print}' "$file" > "$dir/invalid"
expect_invalid peak_reset
awk -F, 'BEGIN {OFS=","} $1=="open" {$11=0} {print}' "$file" > "$dir/invalid"
expect_invalid occlusion
awk -F, 'BEGIN {OFS=","} $1=="open" {$7=0} {print}' "$file" > "$dir/invalid"
expect_invalid wake_reset
echo "4 summaries and 4 negative cases passed."
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o "$dir/Inspect"
for kind in presentation redraw; do
    file="Benchmarks/results/audit/$kind"
    "$dir/Inspect" "$file.csv" > "$dir/result"
    diff -u "$file-summary.csv" "$dir/result"
done
awk -F, 'BEGIN {OFS=","} NR>1 && $1==1 {$4+=99} {print}' Benchmarks/results/audit/redraw.csv > "$dir/invalid"
if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
    echo "Failed to reject a gap between redraw blocks" >&2
    exit 1
fi
echo "2 diagnostic summaries and the interrupted redraw check passed."
for version in 0.7.1 0.8.1; do
    file="Benchmarks/results/idle-$version"
    "$dir/Inspect" "$file.csv" > "$dir/result"
    diff -u "$file-summary.csv" "$dir/result"
done
for edit in 'NR==4 {$2=100}' '$1=="later" {$9=2}' '$1=="repeated" {$10=5}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$file.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid idle run accepted" >&2
        exit 1
    fi
done
echo "2 idle summaries and 3 negative cases passed."
