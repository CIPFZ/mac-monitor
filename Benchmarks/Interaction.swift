// Standalone preview. Exercise app actions directly without sending system events.
@MainActor
private enum Interaction {
    static func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("interaction-\(UUID().uuidString).csv")
        var log = "scenario,passed\n"
        func record(_ name: String, _ passed: Bool) throws {
            log += "\(name),\(passed)\n"
            try log.write(to: file, atomically: true, encoding: .utf8)
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(1150)) }
        guard app.store.preview else { return }
        let initial = app.store.history.points.map(\.time)
        try record("startup", !app.panel.isShown && app.settingsWindow == nil)
        app.panel.behavior = .applicationDefined
        NSApp.activate()
        try await settle()
        func ensureOpen() async throws {
            if !app.panel.isShown { app.showPanel(); try await settle() }
            guard app.panel.isShown, app.panelHost != nil else { throw CocoaError(.userCancelled) }
        }
        app.toggle()
        try await settle()
        try record("open", app.panel.isShown && app.panelHost != nil)
        try await ensureOpen()
        app.toggle()
        try await Task.sleep(for: .milliseconds(60))
        app.toggle()
        try await settle()
        try record("reopen_during_close", app.panel.isShown && app.panelHost != nil)
        try await ensureOpen()
        app.showActivity()
        try await settle()
        try record("immediate_launch_failure", app.panel.isShown && app.store.activityFailure)
        try await ensureOpen()
        app.showSettings()
        try await settle()
        let first = app.settingsWindow
        try record("settings", !app.panel.isShown && first?.isVisible == true)
        first?.miniaturize(nil)
        try await settle()
        try record("minimized", first?.isMiniaturized == true)
        app.showSettings()
        try await settle()
        try record("restore_same_settings", first === app.settingsWindow && first?.isMiniaturized == false && first?.isVisible == true)
        first?.close()
        try await settle()
        try record("close_settings", app.settingsWindow == nil)
        app.toggle()
        try await settle()
        try record("clear_failure", app.panel.isShown && !app.store.activityFailure)
        app.toggle()
        try await settle()
        try record("closed", !app.panel.isShown && app.panelHost == nil)
        try await ensureOpen()
        app.toggle()
        try await Task.sleep(for: .milliseconds(60))
        app.toggle()
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                      timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                      isARepeat: false, keyCode: 53)
        guard let escape else { throw CocoaError(.userCancelled) }
        let consumed = app.handleKeyDown(escape) == nil
        try await settle()
        try record("cancel_reopen_with_escape", consumed && !app.panel.isShown && app.panelHost == nil)
        try await ensureOpen()
        app.showActivity()
        app.showSettings()
        try await settle()
        try record("settings_supersedes_failure", !app.panel.isShown && !app.store.activityFailure && app.settingsWindow?.isVisible == true)
        app.settingsWindow?.close()
        try record("history", !initial.isEmpty && app.store.history.points.map(\.time) == initial)
        log += "# complete\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }
}
