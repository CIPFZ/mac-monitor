// Only used by stacks.sh. Profiling distorts timing; do not mix with footprint runs.
@MainActor
private final class Stacks {
    private weak var host: NSViewController?
    private weak var popover: NSPopover?

    func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        let folder = Bundle.main.bundleURL.deletingLastPathComponent()
        func checkpoint(_ name: String) async throws {
            let trigger = folder.appendingPathComponent(name + ".ready")
            let done = folder.appendingPathComponent(name + ".done")
            try Data(String(getpid()).utf8).write(to: trigger, options: .atomic)
            for _ in 0..<240 {
                if FileManager.default.fileExists(atPath: done.path) { return }
                try await Task.sleep(for: .milliseconds(250))
            }
            throw CocoaError(.userCancelled)
        }
        try await Task.sleep(for: .seconds(9))
        guard !app.panel.isShown, app.store.visibleVolumes.count == 2 else { return }
        app.panel.behavior = .applicationDefined
        try await checkpoint("before")
        app.showPanel()
        try await Task.sleep(for: .seconds(4))
        guard app.panel.isShown, app.panelHost?.view.window?.occlusionState.contains(.visible) == true,
              app.panel.contentSize == NSSize(width: 320, height: 419) else { return }
        host = app.panelHost
        popover = app.panel
        app.panel.close()
        try await Task.sleep(for: .seconds(20))
        guard host == nil, popover == nil, app.panelHost == nil, !app.panel.isShown else { return }
        try await checkpoint("settled")
        try Data().write(to: folder.appendingPathComponent("complete"))
    }
}
