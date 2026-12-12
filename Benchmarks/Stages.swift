// Only compiled into the standalone diagnostic bundle.
import Darwin

@MainActor
final class Stages {
    private var log = "stage,footprint_bytes,heap_bytes,rss_bytes\n"
    private let file = Bundle.main.bundleURL.deletingLastPathComponent()
        .appendingPathComponent("stages-\(UUID().uuidString).csv")

    private func record(_ stage: String) throws {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        guard result == 0 else { throw CocoaError(.fileReadUnknown) }
        log += "\(stage),\(info.ri_phys_footprint),\(stats.size_in_use),\(info.ri_resident_size)\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }

    func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        try record("launch")
        try await Task.sleep(for: .seconds(7))
        guard !app.panel.isShown, let button = app.statusItem.button else { return }
        try record("idle")
        app.panel.behavior = .applicationDefined
        weak var prior: NSViewController?
        do {
            let placeholder = NSViewController()
            placeholder.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 419))
            prior = placeholder
            app.panel.contentViewController = placeholder
            app.panel.contentSize = placeholder.view.frame.size
            app.panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        try await Task.sleep(for: .seconds(6))
        guard app.panel.isShown else { return }
        try record("empty_popover")
        app.panel.close()
        try await Task.sleep(for: .seconds(6))
        guard prior == nil, !app.panel.isShown else { return }
        try record("empty_closed")
        app.showPanel()
        prior = app.panelHost
        try await Task.sleep(for: .seconds(9))
        guard app.panel.isShown, prior != nil else { return }
        try record("panel")
        app.panel.close()
        try await Task.sleep(for: .seconds(7))
        guard prior == nil, !app.panel.isShown else { return }
        try record("panel_closed")
        weak var oldPopover: NSPopover?
        oldPopover = app.panel
        app.replaceClosedPopover()
        try await Task.sleep(for: .seconds(5))
        guard oldPopover == nil else { return }
        try record("popover_released")
        app.showSettings()
        prior = app.settingsWindow?.contentViewController
        try await Task.sleep(for: .seconds(14))
        guard app.settingsWindow?.isVisible == true, prior != nil else { return }
        try record("settings")
        app.settingsWindow?.close()
        try await Task.sleep(for: .seconds(8))
        guard prior == nil, app.settingsWindow == nil else { return }
        try record("settings_released")
        log += "# complete\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }
}
