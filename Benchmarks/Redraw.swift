// Standalone attribution experiment. Keep sampling real metrics and vary only
// presentation in a temporary test copy. No additional polling timer.
@MainActor
final class Redraw {
    static let shared = Redraw()
    private weak var app: AppDelegate?
    private let modes = ["full", "labels", "paused", "paused", "labels", "full"]
    private let file = Bundle.main.bundleURL.deletingLastPathComponent()
        .appendingPathComponent("redraw-\(UUID().uuidString).csv")
    private var log = "block,mode,index,uptime,cpu_seconds,interrupts,package_idle,footprint_bytes,layouts,updates,plots\n"
    private var block = 0
    private var index = -5
    private var started = false
    private var lastTick = 0.0
    private var output: FileHandle?

    private func flush() throws {
        try output?.write(contentsOf: Data(log.utf8))
        log.removeAll(keepingCapacity: true)
    }
    var layouts = 0
    var updates = 0
    var plots = 0
    var mode: String { block < modes.count ? modes[block] : "full" }

    func begin(_ delegate: AppDelegate) async throws {
        try Data(log.utf8).write(to: file, options: .withoutOverwriting)
        output = try FileHandle(forWritingTo: file)
        try output?.seekToEnd()
        log.removeAll(keepingCapacity: true)
        app = delegate
        try await Task.sleep(for: .seconds(6))
        guard delegate.store.preferences.interval == 1, !delegate.panel.isShown else {
            log += "# unexpected initial state\n"
            try flush()
            NSApp.terminate(nil)
            return
        }
        delegate.panel.behavior = .applicationDefined
        delegate.showPanel()
        lastTick = ProcessInfo.processInfo.systemUptime
        started = true
    }

    func tick() {
        guard started, let app, block < modes.count else { return }
        do {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastTick < 2 else { throw ProbeError.interval }
            lastTick = now
            if index >= 0 {
                guard app.panelHost?.view.window?.occlusionState.contains(.visible) == true,
                      app.panel.isShown, app.settingsWindow == nil else { throw ProbeError.interaction }
                let s = try ProcessSample()
                log += "\(block),\(mode),\(index),\(s.time),\(s.cpu),\(s.interrupts),\(s.packageIdle),\(s.footprint),\(layouts),\(updates),\(plots)\n"
            }
            index += 1
            guard index == 21 else { return }
            block += 1
            index = -2
            if block == modes.count { log += "# complete\n" }
            try flush()
            if block == modes.count { NSApp.terminate(nil) }
        } catch {
            log += "# aborted \(error) at \(block)/\(index)\n"
            try? flush()
            NSLog("Redraw: %@", String(describing: error))
            NSApp.terminate(nil)
        }
    }
}
