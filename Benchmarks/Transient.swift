// Unlike Interaction, keep the production transient behavior. A tester clicks
// outside the panel once the ready row appears. No system events are posted.
@MainActor
private enum Transient {
    static func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        guard app.store.preview, let icon = app.statusItem.button else { return }
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("transient-\(UUID().uuidString).csv")
        var log = "scenario,passed\n"
        func record(_ name: String, _ passed: Bool) throws {
            log += "\(name),\(passed)\n"
            try log.write(to: file, atomically: true, encoding: .utf8)
            if !passed { throw CocoaError(.userCancelled) }
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(1100)) }
        func visible() -> Bool {
            app.panel.behavior == .transient && app.panel.isShown &&
            app.panelHost?.view.window?.occlusionState.contains(.visible) == true
        }
        NSApp.activate()
        try await settle()
        let history = app.store.history.points.map(\.time)
        try record("startup_closed", !app.panel.isShown && app.panelHost == nil)
        icon.performClick(nil)
        try await settle()
        let released = { [weak host = app.panelHost, weak popover = app.panel] in
            host == nil && popover == nil
        }
        try record("ready", visible() && app.panel.contentSize == NSSize(width: 320, height: 419))
        let deadline = ContinuousClock.now + .seconds(45)
        while app.panel.isShown && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(200))
        }
        try await settle()
        try record("dismissed", !app.panel.isShown && app.panelHost == nil)
        try record("released", released())
        icon.performClick(nil)
        try await settle()
        try record("reopen", visible() && app.panel.contentSize == NSSize(width: 320, height: 419))
        icon.performClick(nil)
        try await settle()
        try record("toggle_closed", !app.panel.isShown && app.panelHost == nil)
        try record("history", !history.isEmpty && history == app.store.history.points.map(\.time))
        try (log + "# complete\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
