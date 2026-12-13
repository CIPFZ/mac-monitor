// Piggyback on the live sampler, including the first minute before opening.
@MainActor
final class Idle {
    static let shared = Idle()
    private weak var app: AppDelegate?
    private weak var host: NSViewController?
    private weak var popover: NSPopover?
    private var file: FileHandle?
    private var phase = 0
    private let phases = ["before", "once", "repeated", "later"]
    private var phaseStart: Double?
    private var began = 0.0
    private var lastTick = 0.0
    private var opening = false
    private var history: [Double] = []
    private var log = ""
    private var cycles = 0
    private var lastFlush = 0.0

    func begin(_ owner: AppDelegate) {
        app = owner
        do {
            var header = "phase,seconds,cpu_s,footprint,interrupts,package_idle,threads,points,span_s,cycles,prior_popover_alive"
            #if SOAK
            let prefix = "soak"
            header += ",samplers,timers,reads"
            #else
            let prefix = "idle"
            #endif
            header += "\n"
            let url = Bundle.main.bundleURL.deletingLastPathComponent()
                .appendingPathComponent("\(prefix)-\(UUID().uuidString).csv")
            try Data(header.utf8).write(to: url, options: .withoutOverwriting)
            file = try FileHandle(forWritingTo: url)
            try file?.seekToEnd()
            began = ProcessInfo.processInfo.systemUptime
        } catch { finish("file error") }
    }

    private func finish(_ reason: String) {
        app = nil
        try? file?.write(contentsOf: Data((log + "# " + reason + "\n").utf8))
        try? file?.close()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    func tick() {
        guard let app else { return }
        do {
            let s = try ProcessSample()
            #if SOAK
            let duration = phase == 3 ? 7200.0 : 60.0
            #else
            let duration = 60.0
            #endif
            // Keep a late background sample for diagnosis. Inspect still checks
            // every interval, so a delay cannot silently pass the long run.
            guard lastTick == 0 || s.time - lastTick < (duration > 60 ? 60 : 4), app.store.preferences.interval == 1,
                  app.settingsWindow == nil else { throw ProbeError.interval }
            lastTick = s.time
            let samples = app.store.history
            let current = samples.points.map(\.time)
            let expected = history.filter { samples.time - $0 <= CPUHistory.duration }
            guard current.starts(with: expected) else { finish("history lost"); return }
            history = current
            guard !opening, s.time - began >= 9 else { return }
            guard !app.panel.isShown, host == nil, app.panel.contentViewController == nil else {
                throw ProbeError.interaction
            }
            let span = samples.time - (current.first ?? samples.time)
            if phaseStart == nil { phaseStart = s.time }
            log += "\(phases[phase]),\(s.time - began),\(s.cpu),\(s.footprint),\(s.interrupts),\(s.packageIdle),\(s.threads),\(current.count),\(span),\(cycles),\(popover == nil ? 0 : 1)"
            #if SOAK
            log += ",\(Lifecycle.samplers),\(Lifecycle.timers),\(Lifecycle.reads)"
            #endif
            log += "\n"
            let elapsed = s.time - (phaseStart ?? s.time)
            if elapsed == 0 || elapsed >= duration || s.time - lastFlush >= 60 {
                try file?.write(contentsOf: Data(log.utf8))
                log.removeAll(keepingCapacity: true)
                lastFlush = s.time
            }
            guard elapsed >= duration else { return }
            guard span >= 56, span <= 60 else { finish("incomplete history"); return }
            phase += 1
            phaseStart = nil
            if phase == phases.count {
                #if SOAK
                self.app = nil
                Task { @MainActor in
                    let stopped = await Lifecycle.stopAndWait(app.store)
                    finish(stopped ? "complete" : "tasks still running")
                }
                #else
                finish("complete")
                #endif
                return
            }
            if phase == 3 { return }
            opening = true
            Task { @MainActor in
                for _ in 0..<(phase == 1 ? 1 : 5) {
                    guard !app.panel.isShown else { finish("unexpected panel"); return }
                    app.panel.behavior = .applicationDefined
                    app.showPanel()
                    try? await Task.sleep(for: .seconds(1.3))
                    guard app.panel.isShown,
                          app.panelHost?.view.window?.occlusionState.contains(.visible) == true else {
                        finish("panel not visible"); return
                    }
                    host = app.panelHost
                    popover = app.panel
                    app.panel.close()
                    try? await Task.sleep(for: .seconds(1.3))
                    guard host == nil, !app.panel.isShown else { finish("host not released"); return }
                    cycles += 1
                }
                opening = false
            }
        } catch { finish(String(describing: error)) }
    }
}
