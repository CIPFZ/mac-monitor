// Diagnostic only. The high-frequency observer is never used to measure wakeups.
@MainActor
private final class Presentation {
    private let file = Bundle.main.bundleURL.deletingLastPathComponent()
        .appendingPathComponent("presentation-\(UUID().uuidString).csv")
    private var log = "cycle,content,animation,stage,elapsed_ms,footprint_bytes,lifetime_peak_bytes,internal_bytes,heap_bytes,graphics_bytes,purgeable_bytes,rss_bytes,compressed_bytes\n"

    func run(_ app: AppDelegate) async throws {
        defer {
            if !log.hasSuffix("# complete\n") {
                try? (log + "# incomplete\n").write(to: file, atomically: true, encoding: .utf8)
            }
            NSApp.terminate(nil)
        }
        try log.write(to: file, atomically: true, encoding: .utf8)
        try await Task.sleep(for: .seconds(6))
        guard let button = app.statusItem.button else { return }
        let order = [(false, true), (true, true), (true, false), (false, false)]
        let cases = order + order.reversed()
        for (index, pair) in cases.enumerated() {
            let (full, animate) = pair
            guard !app.panel.isShown, app.settingsWindow == nil else { return }
            let label = "\(index),\(full ? "panel" : "empty"),\(animate)"
            app.panel.behavior = .applicationDefined
            app.panel.animates = animate
            let start = ProcessInfo.processInfo.systemUptime
            func record(_ stage: String) throws {
                let s = try ProcessSample()
                let vm = s.vm
                log += "\(label),\(stage),\((s.time - start) * 1000),\(s.footprint),\(vm.ledger_phys_footprint_peak),\(vm.internal),\(s.heap),\(vm.ledger_tag_graphics_footprint),\(vm.ledger_purgeable_nonvolatile),\(s.resident),\(vm.compressed)\n"
            }
            try record("before")
            if full {
                app.showPanel()
            } else {
                let placeholder = NSViewController()
                placeholder.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 419))
                app.panel.contentViewController = placeholder
                app.panel.contentSize = placeholder.view.frame.size
                app.panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                placeholder.view.window?.makeKey()
            }
            for _ in 0..<80 {
                try record("opening")
                try await Task.sleep(for: .milliseconds(16))
            }
            guard app.panel.isShown, app.panel.contentViewController?.view.window?.occlusionState.contains(.visible) == true else { return }
            try record("shown")
            app.panel.close()
            for _ in 0..<55 {
                try record("closing")
                try await Task.sleep(for: .milliseconds(16))
            }
            guard !app.panel.isShown, app.panel.contentViewController == nil else { return }
            try record("closed")
            try log.write(to: file, atomically: true, encoding: .utf8)
        }
        log += "# complete\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }
}
