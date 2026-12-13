// One isolated process per trial. Keep the diagnostic outside the monitored app.
@MainActor
private final class Residency {
    static let shared = Residency()
    var shown: Double?
    private weak var oldPanel: NSPopover?
    private weak var oldHost: NSViewController?
    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    func run(_ app: AppDelegate) async throws {
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("residency-\(UUID().uuidString).csv")
        var log = "cycle,stage,seconds,footprint,heap,graphics,purgeable,lifetime_peak,cpu_s,interrupts,show_ms,history_points,history_span_s,scrollers\n"
        let start = now()
        var cycle = 0
        var pending = "startup"
        defer {
            if !log.hasSuffix("# complete\n") {
                log += "# incomplete \(cycle) \(pending) elapsed_s=\(now() - start)\n"
            }
            // A synchronous write on the main actor can interrupt the very
            // sampling window being tested. Flush all eleven rows after it.
            do { try log.write(to: file, atomically: true, encoding: .utf8) }
            catch { NSLog("无法保存开合测量，%@", error.localizedDescription) }
            NSApp.terminate(nil)
        }
        func record(_ stage: String, latency: Double = 0) throws {
            let s = try ProcessSample()
            let vm = s.vm
            let history = app.store.history
            let span = history.time - (history.points.first?.time ?? history.time)
            let scrolls = app.panelHost?.view.subviews.filter { $0 is NSScrollView }.count ?? 0
            log += "\(cycle),\(stage),\(s.time-start),\(s.footprint),\(s.heap),\(vm.ledger_tag_graphics_footprint),\(vm.ledger_purgeable_nonvolatile),\(vm.ledger_phys_footprint_peak),\(s.cpu),\(s.interrupts),\(latency),\(history.points.count),\(span),\(scrolls)\n"
        }
        func intact(_ times: [Double]) -> Bool {
            let current = app.store.history
            let required = times.filter { current.time - $0 <= CPUHistory.duration }
            guard !required.isEmpty, current.points.map(\.time).starts(with: required) else {
                pending += " prior=\(times.count) unexpired=\(required.count) current=\(current.points.count)"
                if let last = times.last { pending += " last_age_s=\(current.time - last)" }
                return false
            }
            return true
        }
        try await Task.sleep(for: .seconds(10))
        guard !app.panel.isShown, app.store.preferences.interval == 1 else { return }
        app.panel.behavior = .applicationDefined
        try record("before")
        for n in 1...4 {
            cycle = n
            pending = "open"
            let prior = app.store.history.points.map(\.time)
            shown = nil
            let begin = now()
            app.showPanel()
            try await Task.sleep(for: .seconds(3))
            guard let shown, app.panel.isShown else { return }
            pending = "visibility"
            guard app.panelHost?.view.window?.occlusionState.contains(.visible) == true else { return }
            pending = "layout"
            guard app.panel.contentSize == NSSize(width: 320, height: 419) else { return }
            pending = "history"
            guard intact(prior) else { return }
            try record("open", latency: (shown - begin)*1000)
            if n == 1 {
                pending = "steady"
                try await Task.sleep(for: .seconds(20))
                guard app.panel.isShown, app.panelHost?.view.window?.occlusionState.contains(.visible) == true,
                      intact(prior) else { return }
                try record("steady")
            }
            let previous = app.store.history.points.map(\.time)
            pending = "closed"
            oldHost = app.panelHost
            oldPanel = app.panel
            app.panel.close()
            try await Task.sleep(for: .seconds(7))
            guard oldHost == nil, oldPanel == nil, !app.panel.isShown, app.panelHost == nil,
                  intact(previous), app.settingsWindow == nil else { return }
            try record("closed")
        }
        pending = "settled"
        try await Task.sleep(for: .seconds(12))
        guard !app.panel.isShown, let first = app.store.history.points.first,
              app.store.history.time - first.time >= 55 else { return }
        try record("settled")
        log += "# complete\n"
    }
}
