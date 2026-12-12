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

    func begin(_ owner: AppDelegate) {
        app = owner
        do {
            let url = Bundle.main.bundleURL.deletingLastPathComponent()
                .appendingPathComponent("idle-\(UUID().uuidString).csv")
            let header = "phase,seconds,cpu_s,footprint,interrupts,package_idle,threads,points,span_s,cycles,prior_popover_alive\n"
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
            guard lastTick == 0 || s.time - lastTick < 4, app.store.preferences.interval == 1,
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
            log += "\(phases[phase]),\(s.time - began),\(s.cpu),\(s.footprint),\(s.interrupts),\(s.packageIdle),\(s.threads),\(current.count),\(span),\(cycles),\(popover == nil ? 0 : 1)\n"
            let elapsed = s.time - (phaseStart ?? s.time)
            if elapsed == 0 || elapsed >= 60 {
                try file?.write(contentsOf: Data(log.utf8))
                log.removeAll(keepingCapacity: true)
            }
            guard elapsed >= 60 else { return }
            guard span >= 56, span <= 60 else { finish("incomplete history"); return }
            phase += 1
            phaseStart = nil
            if phase == phases.count { finish("complete"); return }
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
