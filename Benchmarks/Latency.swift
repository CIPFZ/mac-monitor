// Appended only to the isolated test build. No system input events are generated.
import Darwin

@MainActor
final class Latency {
    static let shared = Latency()
    private var shownAt: Double?
    private weak var prior: PanelController?
    private weak var previousPopover: NSPopover?
    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    func shown() { shownAt = now() }

    private func footprint() -> UInt64 {
        var info = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        precondition(status == 0)
        return info.ri_phys_footprint
    }

    private func heap() -> UInt64 {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return UInt64(stats.size_in_use)
    }

    func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("timing-\(UUID().uuidString).csv")
        var log = "cycle,sync_ms,did_show_ms,history_preserved,host_released,popover_released,open_bytes,closed_bytes,closed_heap_bytes\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
        try await Task.sleep(for: .seconds(7.5))
        app.panel.behavior = .applicationDefined
        for cycle in 0...5 {
            guard !app.panel.isShown, app.settingsWindow?.isVisible != true else { return }
            shownAt = nil
            let previousTimes = app.store.history.points.map(\.time)
            let start = now()
            app.showPanel()
            let sync = (now() - start) * 1000
            try await Task.sleep(for: .seconds(1.2))
            guard let shownAt, app.panel.isShown, !previousTimes.isEmpty, app.panelHost != nil else { return }
            let preserved = app.store.history.points.map(\.time).starts(with: previousTimes)
            let openBytes = footprint()
            previousPopover = app.panel
            prior = app.panelHost
            app.panel.close()
            try await Task.sleep(for: .seconds(1.5))
            guard !app.panel.isShown else { return }
            log += "\(cycle),\(sync),\((shownAt - start) * 1000),\(preserved),\(prior == nil),\(previousPopover == nil),\(openBytes),\(footprint()),\(heap())\n"
            try log.write(to: file, atomically: true, encoding: .utf8)
        }
        try await Task.sleep(for: .seconds(8))
        log += "# settled_bytes,\(footprint()),heap_bytes,\(heap())\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }
}
