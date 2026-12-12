@MainActor
final class Baseline {
    static let shared = Baseline()
    private weak var app: AppDelegate?
    private var phase = "warmup"
    private var start = 0.0
    private var lastWrite = 0.0
    private var startedAt = Date()
    private var uptime = 0.0
    private var pending = ""
    private var output: FileHandle?
    private var changing = false
    private var finished = false
    private var panelGeneration = 0
    private weak var detached: NSViewController?

    func begin(_ delegate: AppDelegate) {
        app = delegate
        let dir = Bundle.main.bundleURL.deletingLastPathComponent()
        let url = dir.appendingPathComponent("run-\(UUID().uuidString).csv")
        do {
            var header = "phase,epoch,uptime,cpu_seconds,footprint_bytes,resident_bytes,interrupt_wakeups,package_idle_wakeups,threads,shown,visible,generation"
            #if DETAILED_VM
            header += ",lifetime_peak_bytes,internal_bytes,compressed_bytes,graphics_bytes,graphics_compressed_bytes,heap_bytes,external_bytes,device_bytes,regions,purgeable_nonvolatile_bytes"
            #endif
            header += "\n"
            try Data(header.utf8).write(to: url, options: .withoutOverwriting)
            output = try FileHandle(forWritingTo: url)
            try output?.seekToEnd()
            startedAt = Date()
            uptime = ProcessInfo.processInfo.systemUptime
            guard delegate.store.preferences.interval == 1 else { throw ProbeError.interval }
        } catch { finish(String(describing: error)) }
    }

    func panelChanged() { panelGeneration += 1 }

    private func flush() throws {
        try output?.write(contentsOf: Data(pending.utf8))
        pending.removeAll(keepingCapacity: true)
    }

    private func finish(_ reason: String) {
        guard !finished else { return }
        finished = true
        pending += "# \(reason)\n"
        try? flush()
        try? output?.close()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    // Piggyback on an existing sample. No polling timer or per-tick disk I/O.
    func tick() {
        guard !finished, !changing, let app else { return }
        do {
            let s = try ProcessSample()
            let date = Date()
            guard abs(date.timeIntervalSince(startedAt) - (s.time - uptime)) < 3 else {
                throw ProbeError.sleep
            }
            let shown = app.panel.isShown
            let visible = app.panelHost?.view.window?.occlusionState.contains(.visible) == true
            guard shown == (phase == "open"), app.settingsWindow?.isVisible != true,
                  panelGeneration == (phase == "open" ? 1 : (phase == "return" || phase == "released") ? 2 : 0)
            else {
                finish("interaction phase=\(phase) shown=\(shown) generation=\(panelGeneration) settings=\(app.settingsWindow?.isVisible == true)")
                return
            }
            if start == 0 { start = s.time }
            pending += "\(phase),\(date.timeIntervalSince1970),\(s.time),\(s.cpu),\(s.footprint),\(s.resident),\(s.interrupts),\(s.packageIdle),\(s.threads),\(shown ? 1 : 0),\(visible ? 1 : 0),\(panelGeneration)"
            #if DETAILED_VM
            let vm = s.vm
            pending += ",\(vm.ledger_phys_footprint_peak),\(vm.internal),\(vm.compressed),\(vm.ledger_tag_graphics_footprint),\(vm.ledger_tag_graphics_footprint_compressed),\(s.heap),\(vm.external),\(vm.device),\(vm.region_count),\(vm.ledger_purgeable_nonvolatile)"
            #endif
            pending += "\n"
            if s.time - lastWrite >= 30 {
                try flush()
                lastWrite = s.time
            }
            #if RETENTION_CHECK
            let duration: Double = (phase == "return" || phase == "released") ? 60 : 15
            #elseif PROFILE_CHECK
            let duration: Double = phase == "open" ? 120 : phase == "return" ? 60 : 9
            #else
            let duration: Double = phase == "warmup" ? 60 : 600
            #endif
            guard s.time - start >= duration else { return }
            try flush()
            #if RETENTION_CHECK
            if phase == "released" {
                finish(detached == nil ? "complete" : "host still alive")
                return
            }
            if phase == "return" {
                guard let host = app.panelHost else { throw ProbeError.missingPanel }
                detached = host
                app.panel.contentViewController = nil
                phase = "released"
                start = 0
                lastWrite = 0
                return
            }
            #else
            if phase == "return" {
                #if PROFILE_CHECK
                finish("profile")
                #else
                finish("complete")
                #endif
                return
            }
            #endif
            start = 0
            lastWrite = 0
            if phase == "warmup" {
                phase = "closed"
                return
            }
            changing = true
            let opening = phase == "closed"
            Task { @MainActor in
                #if FULL_CHECK
                let before = app.store.history.points.map(\.time)
                guard let oldest = before.first, app.store.history.time - oldest >= 55 else {
                    self.finish("short history before panel change")
                    return
                }
                #endif
                if opening {
                    app.panel.behavior = .applicationDefined
                    app.showPanel()
                } else {
                    guard let host = app.panelHost else { self.finish("missing host"); return }
                    self.detached = host
                    app.panel.close()
                }
                // Keep one-time presentation/dismissal work outside steady-state windows.
                try? await Task.sleep(for: .seconds(3))
                guard app.panel.isShown == opening else {
                    self.finish(String(describing: ProbeError.missingPanel))
                    return
                }
                #if !RETENTION_CHECK
                if !opening && self.detached != nil { self.finish("host still alive"); return }
                #endif
                #if FULL_CHECK
                let history = app.store.history
                let retained = before.filter { history.time - $0 <= CPUHistory.duration }
                guard !retained.isEmpty, history.points.map(\.time).starts(with: retained) else {
                    self.finish("history lost during panel change")
                    return
                }
                #endif
                self.phase = opening ? "open" : "return"
                self.changing = false
            }
        } catch { finish(String(describing: error)) }
    }
}
