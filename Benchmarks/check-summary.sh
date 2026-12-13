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
file=Benchmarks/results/presentation-0.9.2
"$dir/Inspect" "$file.csv" > "$dir/result"
diff -u "$file-summary.csv" "$dir/result"
echo "3 diagnostic summaries and the interrupted redraw check passed."
for version in 0.7.1 0.8.1 0.9.2 0.9.2-repeat 0.9.3; do
    file="Benchmarks/results/idle-$version"
    "$dir/Inspect" "$file.csv" > "$dir/result"
    diff -u "$file-summary.csv" "$dir/result"
done
for edit in 'NR==4 {$2=100}' '$1=="later" {$9=2}' '$1=="repeated" {$10=5}' \
            'NR==1 {$9="wrong"}' 'NR>1 && !/^#/ {$2-=5}' 'NR==30 {$9=2}' \
            'NR==30 {$8=1}' 'NR==30 {$11=0.5}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$file.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid idle run accepted" >&2
        exit 1
    fi
done
echo "5 idle summaries and 8 negative cases passed."

folder=Benchmarks/results/memory-0.9.3
for file in "$folder"/{before,after}-{1,2}.csv; do
    "$dir/Inspect" "$file" > "$dir/result"
    expected=0
    if [[ "$file" == */before-* ]]; then expected=1; fi
    awk -F, -v expected="$expected" 'NR==2 && $11!=expected {exit 1} END {if (NR!=2) exit 1}' "$dir/result"
done
for edit in 'NR==3 {$3+=12}' 'NR==5 {next}' 'NR==6 {$14=1}' 'NR==8 {$8=1}' \
            '$2=="settled" {$13=4}' '/^#/ {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$folder/after-1.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid residency run accepted: $edit" >&2
        exit 1
    fi
done
for file in "$folder"/excluded/*.csv; do
    if "$dir/Inspect" "$file" > /dev/null 2>&1; then
        echo "Invalid residency run accepted: $file" >&2
        exit 1
    fi
done
echo "4 residency traces, 6 negative cases and 2 excluded traces passed."

folder=Benchmarks/results/attribution-0.9.4
for mode in panel empty detached cg masked idle; do
    "$dir/Inspect" "$folder/$mode.csv" > "$dir/result"
    diff -u "$folder/$mode-summary.csv" "$dir/result"
done
for edit in '$3=="closed" {$19=1}' '$3=="settled" {$20=3}' '$3=="later" {$22=1}' \
            '$3=="openingPeak" {$12=100}' 'NR==5 {$4+=12}' 'NR==4 {$1="empty"}' \
            '$3=="shown" {$19=0}' 'NR==7 {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$folder/panel.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid attribution run accepted: $edit" >&2
        exit 1
    fi
done
echo "5 attribution traces, 1 idle trace and 8 negative cases passed."

xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/CurveStacks.swift -o "$dir/CurveStacks"
touch "$dir/complete"
cat > "$dir/before.txt" <<'TREE'
malloc_history Report Version:  2.0
Identifier:      local.monitor.Stacks
Call graph:
    3 (816K) << TOTAL >>
      3 (816K) img_image  (in CoreGraphics)
      + 3 (816K) CMMParaCurveTag::MakeTRC(...)  (in ColorSync)
      +   3 (816K) CMMBase::NewInternal(...)  (in ColorSync)
Binary Images:
TREE
sed -e 's/img_image/ripc_DrawShading/' -e 's/MakeTRC/MakeInvertedTRC/' "$dir/before.txt" > "$dir/settled.txt"
"$dir/CurveStacks" "$dir" > "$dir/groups"
grep -qx 'image,1,0,-816' "$dir/groups"
grep -qx 'shading,0,1,816' "$dir/groups"
awk -F, 'NR>1 {total += $2+$3} END {exit (total != 2)}' "$dir/groups"
echo "Synthetic ColorSync grouping passed."

file=Benchmarks/results/stability-0.9.2
"$dir/Summarize" "$file.csv" > "$dir/result"
diff -u "$file-summary.csv" "$dir/result"
"$dir/Summarize" "$file.csv" --minutes > "$dir/result"
diff -u "$file-minutes.csv" "$dir/result"
echo "Full stability summary and per-minute trends passed."

# Synthetic counters only. The four-second phase transitions are outside each window.
head -n 1 Benchmarks/results/audit/repeat-0.8.0.csv > "$dir/full"
awk 'BEGIN {
    OFS=","
    split("warmup closed open return", names)
    for (p=1; p<=4; p++) {
        step=(p==3 ? 1 : 3)
        for (t=0; t<=(p==1 ? 60 : 600); t+=step) {
            s=start+t
            print names[p],s,s,s/100,10000000+t*10000,30000000,2*s,s,4,(p==3),(p==3),(p>2 ? p-2 : 0),20000000,0,0,1000000,0,2000000,0,0,150,0
        }
        start=s+4
    }
    print "# complete"
}' >> "$dir/full"
"$dir/Summarize" "$dir/full" --minutes > "$dir/minutes"
awk -F, 'NR==1 {next}
    {m=(NR-2)%10+1}
    $2!=m || $3!=60 || sprintf("%.6f",$4)!=sprintf("%.6f",9.7+0.6*m) || $5!=2 || $6!=1 || $7!=1 || $8!=2 || $9!=1 {bad=1}
    END {exit (bad || NR!=31)}' "$dir/minutes"
for edit in 'NR==8 {next}' 'NR==29 {next}' '$1=="open" && $2==702 {next}' \
            '$1=="return" {$3+=12}' 'NR==2 {$5="inf"}' 'NR==1 {$18="wrong"}' \
            '$1=="return" && $2>1870 {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$dir/full" > "$dir/invalid"
    if "$dir/Summarize" "$dir/invalid" --minutes > /dev/null 2>&1; then
        echo "Unreliable minute analysis accepted: $edit" >&2
        exit 1
    fi
done
echo "30 synthetic minute windows and 7 negative cases passed."

folder=Benchmarks/results/release-0.9.7
for kind in baseline idle residency; do
    "$dir/Inspect" "$folder/$kind.csv" > "$dir/result"
    diff -u "$folder/$kind-summary.csv" "$dir/result"
done
diff -u Benchmarks/results/interaction-0.9.5.csv "$folder/interaction.csv"
diff -u Benchmarks/results/devices-0.9.6.csv "$folder/devices.csv"
echo "0.9.7 resource summaries, interaction and device records matched. External click remains separate."

folder=Benchmarks/results/review-0.9.8
for kind in idle residency; do
    "$dir/Inspect" "$folder/$kind.csv" > "$dir/result"
    diff -u "$folder/$kind-summary.csv" "$dir/result"
done
# Older versions intentionally reused a popover. Check every closed sample
# for this version, not just the last flag printed in each phase summary.
awk -F, 'NR>1 && !/^#/ && $11!=0 {exit 1}' "$folder/idle.csv"
diff -u Benchmarks/results/release-0.9.7/interaction.csv "$folder/interaction.csv"
echo "0.9.8 resource summaries, popover release and interaction checks passed."
