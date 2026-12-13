// Separate processes, same fixture. No application, windows or live login service.
import AppKit
import Darwin

@main @MainActor
enum Memory {
    static func snapshot(_ stage: String) {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        precondition(result == 0)
        print("\(stage),\(info.ri_phys_footprint),\(stats.size_in_use),\(info.ri_resident_size)")
        fflush(nil)
    }

    static func main() {
        print("stage,footprint_bytes,heap_bytes,rss_bytes")
        snapshot("start")
        let store = MonitorStore(preview: true)
        snapshot("fixture")
        weak var prior: NSViewController?
        autoreleasepool {
            let host = PanelController(store: store, actions: PanelActions(), maxHeight: 610)
            prior = host
            host.view.setFrameSize(host.panelFittingSize)
            host.view.layoutSubtreeIfNeeded()
            snapshot("panel")
            withExtendedLifetime(host) {}
        }
        precondition(prior == nil)
        snapshot("panel_released")
        autoreleasepool {
            let host = SettingsController(store: store)
            prior = host
            host.view.setFrameSize(NSSize(width: 460, height: 370))
            host.view.layoutSubtreeIfNeeded()
            snapshot("settings")
            withExtendedLifetime(host) {}
        }
        precondition(prior == nil)
        snapshot("settings_released")
        withExtendedLifetime(store) {}
    }
}
