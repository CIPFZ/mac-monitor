// Standalone preview. Exercise app actions directly without sending system events.
@MainActor
private enum Interaction {
    final class LoginSpy: LoginService {
        var status = LoginStatus.enabled
        var writes = 0
        func setEnabled(_ enabled: Bool) async throws { writes += 1 }
        func openSettings() {}
    }
    static let login = LoginSpy()

    static func run(_ app: AppDelegate) async throws {
        defer { NSApp.terminate(nil) }
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("interaction-\(UUID().uuidString).csv")
        var log = "scenario,passed\n"
        var failures = "scenario,active,panel_shown,panel_key,activity_failure,settings_visible,settings_key\n"
        func record(_ name: String, _ passed: Bool) throws {
            log += "\(name),\(passed)\n"
            try log.write(to: file, atomically: true, encoding: .utf8)
            if !passed {
                let panelKey = app.panelHost?.viewIfLoaded?.window?.isKeyWindow == true
                let settings = app.settingsWindow
                failures += "\(name),\(NSApp.isActive),\(app.panel.isShown),\(panelKey)," +
                    "\(app.store.activityFailure),\(settings?.isVisible == true),\(settings?.isKeyWindow == true)\n"
                try failures.write(to: file.appendingPathExtension("failures"), atomically: true, encoding: .utf8)
            }
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(1150)) }
        func checkThemes(_ view: NSView, _ scenario: String) async throws {
            let original = app.store.preferences.theme
            let window = view.window
            let size = view.bounds.size
            let modes: [(Theme, NSAppearance.Name)] = [(.dark, .darkAqua), (.light, .aqua)]
            for (theme, expected) in modes {
                app.store.preferences.theme = theme
                try await settle()
                let match = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
                try record(scenario + (theme == .dark ? "_dark" : "_light"),
                           match == expected && view.window === window && window?.isVisible == true &&
                           view.bounds.size == size)
            }
            app.store.preferences.theme = original
            try await settle()
        }
        guard app.store.preview else { return }
        let initial = app.store.history.points.map(\.time)
        try record("startup", !app.panel.isShown && app.settingsWindow == nil)
        let reopenClosed = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        try record("relaunch_closed", !reopenClosed && !app.panel.isShown && app.settingsWindow == nil)
        app.panel.behavior = .applicationDefined
        NSApp.activate()
        try await settle()
        func ensureOpen() async throws {
            if !app.panel.isShown { app.showPanel(); try await settle() }
            guard app.panel.isShown, app.panelHost != nil else { throw CocoaError(.userCancelled) }
        }
        guard let icon = app.statusItem.button else { throw CocoaError(.userCancelled) }
        icon.performClick(nil)
        try await settle()
        try record("open", app.panel.isShown && app.panelHost != nil)
        try await ensureOpen()
        try checkNavigation(app, record: record)
        // Constrain the current popover, then let the normal display
        // callback restore its height from the real screen.
        if let host = app.panelHost {
            let reopenPanel = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
            try record("relaunch_panel", !reopenPanel && app.panelHost === host && app.panel.isShown && app.settingsWindow == nil)
            try await checkThemes(host.view, "panel")
            let size = app.panel.contentSize
            host.updateHeightLimit(240)
            try await settle()
            try record("compact_screen", app.panelHost === host && app.panel.contentSize.height == 240 &&
                       host.view.subviews.first is NSScrollView && host.view.subviews.last?.frame.maxY == 240)
            app.applicationDidChangeScreenParameters(Notification(name: NSApplication.didChangeScreenParametersNotification))
            try await settle()
            try record("restore_screen", app.panelHost === host && app.panel.contentSize == size &&
                       host.view.subviews.last?.frame.maxY == size.height)
        }
        icon.performClick(nil)
        try await Task.sleep(for: .milliseconds(60))
        app.toggle()
        try await settle()
        try record("reopen_during_close", app.panel.isShown && app.panelHost != nil)
        try await ensureOpen()
        app.showActivity()
        try await settle()
        try record("immediate_launch_failure", app.panel.isShown && app.store.activityFailure)
        try await ensureOpen()
        try checkSettingsKey(app)
        try await settle()
        try record("space_opens_settings", !app.panel.isShown && app.settingsWindow?.isVisible == true)
        if app.settingsWindow == nil { app.showSettings(); try await settle() }
        let first = app.settingsWindow
        try record("settings", !app.panel.isShown && first?.isVisible == true)
        try record("settings_key", first?.isKeyWindow == true)
        try record("settings_size", first?.contentView?.bounds.size == NSSize(width: 460, height: 370))
        let reopenSettings = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
        try record("relaunch_settings", !reopenSettings && !app.panel.isShown &&
                   app.settingsWindow === first && first?.isKeyWindow == true)
        try record("login_initial_read", app.store.login.status == .enabled && login.writes == 0)
        login.status = .disabled
        app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        try await settle()
        try record("login_disabled_externally", app.store.login.status == .disabled && login.writes == 0)
        if let view = first?.contentView { try await checkThemes(view, "settings") }
        first?.miniaturize(nil)
        try await settle()
        try record("minimized", first?.isMiniaturized == true)
        app.showSettings()
        try await settle()
        try record("restore_same_settings", first === app.settingsWindow && first?.isMiniaturized == false && first?.isVisible == true)
        // The panel can be visible without being the target of Command-W.
        try record("restored_settings_key", first?.isKeyWindow == true && NSApp.keyWindow === first)
        if let first {
            try key(first, 13, "w", modifiers: .command)
        }
        try await settle()
        try record("command_w", app.settingsWindow == nil)
        if app.settingsWindow != nil { first?.close(); try await settle() }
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
        try record("login_stays_disabled", app.store.login.status == .disabled && login.writes == 0)
        app.settingsWindow?.close()
        try record("history", !initial.isEmpty && app.store.history.points.map(\.time) == initial)
        log += "# complete\n"
        try log.write(to: file, atomically: true, encoding: .utf8)
    }

    // Send only to the test app's own AppKit window. No global event posting.
    private static func key(_ window: NSWindow, _ code: UInt16, _ text: String,
                            modifiers: NSEvent.ModifierFlags = []) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        else { throw CocoaError(.userCancelled) }
        NSApp.sendEvent(event)
    }

    private static func checkNavigation(_ app: AppDelegate, record: (String, Bool) throws -> Void) throws {
        guard let host = app.panelHost, let window = host.view.window else { throw CocoaError(.userCancelled) }
        let buttons = host.view.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
        guard buttons.count == 3 else { throw CocoaError(.userCancelled) }
        try record("can_focus", buttons.allSatisfy { $0.canBecomeKeyView })
        try record("key_order", buttons[0].title == "打开活动监视器" &&
            buttons[1].accessibilityLabel() == "设置" && buttons[2].accessibilityLabel() == "更多" &&
            buttons[0].nextValidKeyView === buttons[1] && buttons[1].nextValidKeyView === buttons[2])
        try record("active", NSApp.isActive)
        try record("key_window", window.isKeyWindow)
        window.makeFirstResponder(nil)
        for (index, name) in ["tab_activity", "tab_settings", "tab_more", "tab_wrap"].enumerated() {
            try key(window, 48, "\t")
            try record(name, window.firstResponder === buttons[index % 3])
        }
        try key(window, 48, "\u{19}", modifiers: .shift)
        try record("backtab_more", window.firstResponder === buttons[2])
    }

    private static func checkSettingsKey(_ app: AppDelegate) throws {
        guard let host = app.panelHost, let window = host.view.window else { throw CocoaError(.userCancelled) }
        window.makeFirstResponder(nil)
        try key(window, 48, "\t")
        try key(window, 48, "\t")
        if let button = window.firstResponder as? NSButton, button.toolTip == "设置" {
            try key(window, 49, " ")
        }
    }
}
