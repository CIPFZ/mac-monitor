#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-}"
source_dir=Sources
if [[ ( "$mode" == --residency || "$mode" == --profile-vm || "$mode" == --idle || "$mode" == --interaction ) && -n "${2:-}" ]]; then
    source_dir="$2"
    test -f "$source_dir/Monitor/App.swift"
fi
case "$mode" in
    ""|--stacks|--interaction|--transient|--idle|--latency|--stages|--preview-many) set -- ;;
    --attribution)
        probe="${2:-panel}"
        source_dir="${3:-Sources}"
        test -f "$source_dir/Monitor/App.swift"
        case "$probe" in
            panel|empty|detached) ;;
            *) echo "Expected panel, empty or detached" >&2; exit 2 ;;
        esac
        set -- -D DETAILED_VM ;;
    --residency|--presentation|--redraw) set -- -D DETAILED_VM ;;
    --full-vm) set -- -D DETAILED_VM -D FULL_CHECK ;;
    --profile-vm) set -- -D DETAILED_VM -D PROFILE_CHECK ;;
    --profile) set -- -D PROFILE_CHECK ;;
    --retention) set -- -D RETENTION_CHECK ;;
    *) echo "Usage: $0 [--stacks|--attribution [panel|empty|detached] [Sources]|--residency [Sources]|--full-vm|--interaction [Sources]|--transient|--idle [Sources]|--profile-vm [Sources]|--retention|--latency|--profile|--stages|--presentation|--redraw|--preview-many]" >&2; exit 2 ;;
esac
mkdir -p .build
dir="$(mktemp -d "$PWD/.build/baseline.XXXXXX")"
cp -R "$source_dir" "$dir/Sources"
main="$dir/Sources/Monitor/App.swift"
store="$dir/Sources/Monitor/Services/MonitorStore.swift"
# Keep the app and ordinary test builds free of instrumentation.
sed -i '' 's/^    private /    fileprivate /' "$main"
if [[ "$mode" == --interaction ]]; then
    sed -i '' -e 's/@objc private func toggle()/@objc fileprivate func toggle()/' -e 's/AppDelegate(preview: args.contains("--preview"))/AppDelegate(preview: true)/' \
        -e 's/guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else/guard let url = Optional<URL>.none else/' \
        -e '/^        store.start()$/a\
        Task { do { try await Interaction.run(self) } catch { NSApp.terminate(nil) } }
' "$main"
    grep -q 'AppDelegate(preview: true)' "$main"
    grep -q 'guard let url = Optional<URL>.none' "$main"
    grep -q 'try await Interaction.run' "$main"
    cat Benchmarks/Interaction.swift >> "$main"
elif [[ "$mode" == --transient ]]; then
    sed -i '' -e 's/AppDelegate(preview: args.contains("--preview"))/AppDelegate(preview: true)/' \
        -e '/^        store.start()$/a\
        Task { do { try await Transient.run(self) } catch { NSApp.terminate(nil) } }
' "$main"
    grep -q 'AppDelegate(preview: true)' "$main"
    grep -q 'try await Transient.run' "$main"
    cat Benchmarks/Transient.swift >> "$main"
elif [[ "$mode" == --preview-many ]]; then
    sed -i '' -e 's/AppDelegate(preview: args.contains("--preview"))/AppDelegate(preview: true)/' \
        -e 's/if CommandLine.arguments.contains("--show-panel") { showPanel() }/showPanel()/' "$main"
    sed -i '' '/^        volumes = \[$/,/^        \]$/ { 
        /^        \]$/a\
        for i in 3...16 {\
            volumes.append(Volume(id: "demo:\\(i)", path: "/Volumes/example-\\(i)", name: "备份磁盘和超长卷名演示 Sample volume \\(i)", capacity: 100_000_000_000, available: Int64(i) * 3_000_000_000))\
        }
    }' "$store"
    grep -q 'AppDelegate(preview: true)' "$main"
    grep -q 'for i in 3...16' "$store"
elif [[ "$mode" == --idle ]]; then
    sed -i '' -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e 's/button.action = #selector(toggle)/button.action = nil/' \
        -e 's/button.toolTip = store.preview .*/button.toolTip = "监视器 · 自动测试中"/' \
        -e '/^        store.start()$/i\
        Idle.shared.begin(self)
' "$main"
    sed -i '' -e 's/Preferences(defaults: preview ? nil : .standard)/Preferences(defaults: nil)/' \
        -e '/self?.accept(ticks, sample)/a\
                Idle.shared.tick()
' "$store"
    grep -q 'button.action = nil' "$main"
    grep -q 'Preferences(defaults: nil)' "$store"
    grep -q 'Idle.shared.begin' "$main"
    grep -q 'MockLoginService()' "$main"
    grep -q 'Idle.shared.tick' "$store"
    cat Benchmarks/ProcessSample.swift Benchmarks/Idle.swift >> "$main"
elif [[ "$mode" == --redraw ]]; then
    sed -i '' -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e '/^        store.start()$/a\
        Task { do { try await Redraw.shared.begin(self) } catch { NSApp.terminate(nil) } }
' "$main"
    sed -i '' '/self?.accept(ticks, sample)/a\
                Redraw.shared.tick()
' "$store"
    views="$dir/Sources/Monitor/Views"
    sed -i '' -e '/^    private func observeLayout() {/a\
        Redraw.shared.layouts += 1
' -e '/^        metrics.update(history:/i\
        Redraw.shared.updates += 1\
        if Redraw.shared.mode == "paused" { return }
' -e 's/^        plot.history = history$/        if Redraw.shared.mode == "full" { plot.history = history }/' "$views/Panel.swift"
    sed -i '' '/guard let context = NSGraphicsContext.current/a\
        Redraw.shared.plots += 1
' "$views/Chart.swift"
    test "$(grep -c 'Redraw.shared' "$views/Panel.swift")" -eq 4
    grep -q 'Redraw.shared.plots' "$views/Chart.swift"
    grep -q 'Redraw.shared.tick' "$store"
    grep -q 'Redraw.shared.begin' "$main"
    cat Benchmarks/ProcessSample.swift Benchmarks/Redraw.swift >> "$main"
elif [[ "$mode" == --attribution || "$mode" == --stacks ]]; then
    probe_class=Attribution
    if [[ "$mode" == --stacks ]]; then probe_class=Stacks; fi
    sed -i '' -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e 's/button.action = #selector(toggle)/button.action = nil/' \
        -e '/^        store.start()$/a\
        Task { do { try await ProbeTask.run(self) } catch { NSApp.terminate(nil) } }
' "$main"
    sed -i '' 's/Preferences(defaults: preview ? nil : .standard)/Preferences(defaults: nil)/' "$store"
    sed -i '' "s/ProbeTask.run/$probe_class().run/" "$main"
    grep -q "$probe_class().run" "$main"
    grep -q 'MockLoginService()' "$main"
    grep -q 'Preferences(defaults: nil)' "$store"
    cat Benchmarks/ProcessSample.swift "Benchmarks/$probe_class.swift" >> "$main"
elif [[ "$mode" == --residency ]]; then
    sed -i '' -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e 's/button.action = #selector(toggle)/button.action = nil/' \
        -e '/^        store.start()$/a\
        Task { do { try await Residency.shared.run(self) } catch { NSApp.terminate(nil) } }
' -e '/func popoverDidShow(_ notification: Notification) {/a\
        Residency.shared.shown = ProcessInfo.processInfo.systemUptime
' "$main"
    sed -i '' 's/Preferences(defaults: preview ? nil : .standard)/Preferences(defaults: nil)/' "$store"
    test "$(grep -c 'Residency.shared' "$main")" -eq 2
    grep -q 'MockLoginService()' "$main"
    grep -q 'Preferences(defaults: nil)' "$store"
    cat Benchmarks/ProcessSample.swift Benchmarks/Residency.swift >> "$main"
elif [[ "$mode" == --presentation ]]; then
    sed -i '' -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e '/^        store.start()$/a\
        Task { do { try await Presentation().run(self) } catch { NSLog("Presentation: %@", String(describing: error)) } }
' "$main"
    grep -q 'Presentation().run' "$main"
    grep -q 'MockLoginService()' "$main"
    cat Benchmarks/ProcessSample.swift Benchmarks/Presentation.swift >> "$main"
elif [[ "$mode" == --stages ]]; then
    sed -i '' -e '/^        replaceClosedPopover()$/d' \
        -e 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' \
        -e '/^        store.start()$/a\
        Task { do { try await Stages().run(self) } catch { NSLog("Stages: %@", String(describing: error)) } }
' "$main"
    grep -q 'Stages().run' "$main"
    grep -q 'MockLoginService()' "$main"
    cat Benchmarks/Stages.swift >> "$main"
elif [[ "$mode" == --latency ]]; then
    sed -i '' -e '/^        store.start()$/a\
        Task { do { try await Latency.shared.run(self) } catch { NSLog("Latency: %@", String(describing: error)) } }
' -e '/func popoverDidShow(_ notification: Notification) {/a\
        Latency.shared.shown()
' "$main"
    grep -q 'Latency.shared.run' "$main"
    grep -q 'Latency.shared.shown' "$main"
    cat Benchmarks/Latency.swift >> "$main"
else
    if [[ "$mode" == --retention ]]; then
        # Retain the host until the diagnostic explicitly releases it.
        sed -i '' -e '/^        panel.contentViewController = nil$/d' -e '/^        replaceClosedPopover()$/d' "$main"
    fi
    sed -i '' -e '/^        store.start()$/i\
        Baseline.shared.begin(self)
' -e '/func popoverDidShow(_ notification: Notification) {/a\
        Baseline.shared.panelChanged()
' -e '/func popoverDidClose(_ notification: Notification) {/a\
        Baseline.shared.panelChanged()
' "$main"
    sed -i '' -e '/self?.accept(ticks, sample)/a\
                Baseline.shared.tick()
' "$store"
    grep -q 'Baseline.shared.begin' "$main"
    test "$(grep -c 'Baseline.shared.panelChanged' "$main")" -eq 2
    grep -q 'Baseline.shared.tick' "$store"
    cat Benchmarks/ProcessSample.swift Benchmarks/Baseline.swift >> "$main"
fi
name=MonitorBaseline
if [[ "$mode" == --stacks ]]; then name=MonitorStacks; fi
if [[ "$mode" == --attribution ]]; then name="MonitorAttribution$probe"; fi
if [[ "$mode" == --residency ]]; then name=MonitorResidency; fi
if [[ "$mode" == --full-vm ]]; then
    name=MonitorStability
    sed -i '' -e 's/button.action = #selector(toggle)/button.action = nil/' \
        -e 's/button.toolTip = store.preview .*/button.toolTip = "监视器 · 自动测试中"/' "$main"
    grep -q 'button.action = nil' "$main"
    sed -i '' 's/MonitorStore(preview: preview)/MonitorStore(preview: preview, loginService: MockLoginService())/' "$main"
    sed -i '' 's/Preferences(defaults: preview ? nil : .standard)/Preferences(defaults: nil)/' "$store"
    grep -q 'MockLoginService()' "$main"
    grep -q 'Preferences(defaults: nil)' "$store"
fi
if [[ "$mode" == --interaction ]]; then name=MonitorInteraction; fi
if [[ "$mode" == --transient ]]; then name=MonitorTransient; fi
if [[ "$mode" == --idle ]]; then name=MonitorIdle; fi
if [[ "$mode" == --redraw ]]; then name=MonitorRepaint; fi
if [[ "$mode" == --presentation ]]; then name=MonitorPresentation; fi
if [[ "$mode" == --preview-many ]]; then name=MonitorPreview; fi
if [[ "$mode" == --profile || "$mode" == --profile-vm ]]; then name=MonitorProfile; fi
app="$dir/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swiftc "$@" -O -whole-module-optimization -swift-version 6 -parse-as-library \
    -module-cache-path "$PWD/.build/ModuleCache" -target "$(uname -m)-apple-macos14.0" \
    -module-name Monitor "$dir"/Sources/Monitor/*.swift "$dir"/Sources/Monitor/*/*.swift \
    -o "$app/Contents/MacOS/Monitor"
cp Resources/Info.plist "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "local.monitor.${name#Monitor}" "$plist"
plutil -replace CFBundleName -string "$name" "$plist"
plutil -replace CFBundleDisplayName -string "$name" "$plist"
if [[ "$mode" == --attribution ]]; then plutil -insert ProbeMode -string "$probe" "$plist"; fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"
