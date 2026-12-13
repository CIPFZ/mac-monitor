#!/bin/bash
# Validate both the pre-audit CSV and the expanded VM format against saved traces.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir=$(mktemp -d "$PWD/.build/summary.XXXXXX")
trap 'rm -rf "$dir"' EXIT
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Summarize.swift -o "$dir/Summarize"
fixtures=Benchmarks/Fixtures
for kind in profile profile-vm; do
    "$dir/Summarize" "$fixtures/$kind.csv" > "$dir/result"
    diff -u "$fixtures/$kind-summary.csv" "$dir/result"
done
file="$fixtures/profile-vm.csv"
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
echo "2 summaries and 4 negative cases passed."
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o "$dir/Inspect"
for kind in presentation redraw idle residency panel empty detached; do
    "$dir/Inspect" "$fixtures/$kind.csv" > "$dir/result"
    diff -u "$fixtures/$kind-summary.csv" "$dir/result"
done
awk -F, 'NR>1 && !/^#/ && $11!=0 {exit 1}' "$fixtures/idle.csv"
for edit in 'NR>1 && $1==1 {$4+=99}' 'NR>1 && !/^#/ {$10=0}' \
            'NR>1 && !/^#/ {$11=0}' 'NR>1 && !/^#/ {$11=NR}' \
            'NR==4 {$11-=1}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$fixtures/redraw.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid redraw run accepted: $edit" >&2
        exit 1
    fi
done
echo "7 diagnostic summaries, popover release and 5 invalid redraw cases passed."
file="$fixtures/idle"
for edit in 'NR==4 {$2=100}' '$1=="later" {$9=2}' '$1=="repeated" {$10=5}' \
            'NR==1 {$9="wrong"}' 'NR>1 && !/^#/ {$2-=5}' 'NR==30 {$9=2}' \
            'NR==30 {$8=1}' 'NR==30 {$11=0.5}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$file.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid idle run accepted" >&2
        exit 1
    fi
done
echo "8 invalid idle cases rejected."

# Extend just the final idle window with synthetic three-second samples.
awk -F, 'BEGIN {OFS=","}
    NR==1 {print $0,"samplers","timers","reads"; next}
    $1=="later" {
        for (t=0; t<=7200; t+=3)
            print "later",300+t,10+t/100,20000000+t*1000,10000+t,500+t,5,20,57,6,0,1,1,0
        print "# complete"
        exit
    }
    {print $0,1,1,0}' "$file.csv" > "$dir/soak"
"$dir/Inspect" "$dir/soak" > "$dir/result"
awk -F, 'NR==5 && ($1!="later" || $2!=7200 || $3!=2401 || $4!=23.6) {bad=1}
    NR>5 && ($1!="later_" (NR-5) || $2!=900 || $3!=301 ||
             sprintf("%.6f",$4)!=sprintf("%.6f",20.45+(NR-6)*0.9) || $6!=1 || $7!=1) {bad=1}
    END {exit (bad || NR!=13)}' "$dir/result"
for edit in 'NR==100 {next}' 'NR==100 {$11=1}' 'NR==100 {$12=2}' 'NR==100 {$13=0}' \
            'NR==100 {$14=2}' '$1=="later" && $2>=7500 {next}' '/^#/ {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$dir/soak" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid soak run accepted: $edit" >&2
        exit 1
    fi
done
echo "Two-hour summary, 8 trend windows and 7 invalid soak cases passed."

# A panel with a scroll container is also a valid trace.
awk -F, 'BEGIN {OFS=","} $2=="open" || $2=="steady" {$14=1} {print}' "$fixtures/residency.csv" > "$dir/scroll"
"$dir/Inspect" "$dir/scroll" > "$dir/result"
awk -F, 'NR==2 && $11!=1 {exit 1} END {if (NR!=2) exit 1}' "$dir/result"
for edit in 'NR==3 {$3+=12}' 'NR==5 {next}' 'NR==6 {$14=1}' 'NR==8 {$8=1}' \
            '$2=="settled" {$13=4}' '/^#/ {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$fixtures/residency.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid residency run accepted: $edit" >&2
        exit 1
    fi
done
echo "Scroll container and 6 invalid residency cases passed."

for edit in '$3=="closed" {$19=1}' '$3=="settled" {$20=3}' '$3=="later" {$22=1}' \
            '$3=="openingPeak" {$12=100}' 'NR==5 {$4+=12}' 'NR==4 {$1="empty"}' \
            '$3=="shown" {$19=0}' 'NR==7 {next}'; do
    awk -F, "BEGIN {OFS=\",\"} $edit {print}" "$fixtures/panel.csv" > "$dir/invalid"
    if "$dir/Inspect" "$dir/invalid" > /dev/null 2>&1; then
        echo "Invalid attribution run accepted: $edit" >&2
        exit 1
    fi
done
echo "8 invalid attribution cases rejected."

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

file="$fixtures/stability"
"$dir/Summarize" "$file.csv" > "$dir/result"
diff -u "$file-summary.csv" "$dir/result"
"$dir/Summarize" "$file.csv" --minutes > "$dir/result"
diff -u "$file-minutes.csv" "$dir/result"
echo "Full stability summary and per-minute trends passed."

# Synthetic counters only. The four-second phase transitions are outside each window.
head -n 1 "$fixtures/profile-vm.csv" > "$dir/full"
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
