import AppKit

@main
struct MonitorApp {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.contains("--diagnose") {
            let device = SystemMetrics.device()
            let memory = SystemMetrics.memory()
            var cpu = CPUHistory()
            for _ in 0...2 {
                cpu.record(SystemMetrics.cpu(), at: ProcessInfo.processInfo.systemUptime)
                Thread.sleep(forTimeInterval: 0.5)
            }
            print(device.name, device.chip)
            print("CPU", cpu.current.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
            print("内存", Display.memory(memory), memory.pressure.rawValue, "Swap", Display.swap(memory.swap))
            for disk in VolumeReader.read() ?? [] {
                print(disk.name, Display.available(disk), disk.persistent ? "UUID" : "会话")
            }
            return
        }
        do {
            guard let instance = try InstanceLock.acquire() else { return }
            withExtendedLifetime(instance) { run(args) }
        } catch {
            NSLog("无法获取监视器运行锁，%@", error.localizedDescription)
        }
    }

    @MainActor private static func run(_ args: [String]) {
        let app = NSApplication.shared
        let delegate = AppDelegate(preview: args.contains("--preview"))
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let store: MonitorStore
    private var statusItem: NSStatusItem!
    private var panel = NSPopover()
    private enum CloseState { case idle, closing, reopening }
    private var closeState = CloseState.idle
    private var activityRequest: UUID?
    private var settingsWindow: NSWindow?
    private var settingsOrigin: NSPoint?
    private var settingsScrollOffset: CGFloat = 0
    private var panelHost: PanelController? {
        panel.contentViewController as? PanelController
    }
    private var keyEvents: Any?

    init(preview: Bool) { store = MonitorStore(preview: preview) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let icon = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "监视器")
            icon?.isTemplate = true
            button.image = icon
            if icon == nil { button.title = "监" }
            button.toolTip = store.preview ? "监视器 · 模拟数据" : "监视器"
            button.target = self
            button.action = #selector(toggle)
        }
        panel.behavior = .transient
        panel.delegate = self
        store.preferences.themeChanged = { [weak self] in self?.applyAppearance() }
        applyAppearance()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(mountChanged), name: name, object: nil)
        }
        keyEvents = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
        store.start()
        if CommandLine.arguments.contains("--show-panel") { showPanel() }
    }

    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 53 && (panel.isShown || closeState == .reopening) && panelHost?.menuOpen != true {
            dismissPanel()
            return nil
        }
        guard event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command else {
            return event
        }
        switch event.charactersIgnoringModifiers {
        case "w":
            if panel.isShown || closeState == .reopening { dismissPanel() }
            else { NSApp.keyWindow?.performClose(nil) }
            return nil
        case "q":
            NSApp.terminate(nil)
            return nil
        default:
            return event
        }
    }

    static func unmountedPath(from note: Notification) -> String? {
        guard note.name == NSWorkspace.didUnmountNotification,
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
              url.isFileURL else { return nil }
        return url.path
    }

    @objc private func mountChanged(_ note: Notification) {
        store.refreshVolumes(unmountedPath: Self.unmountedPath(from: note))
    }
    @objc private func sleeping(_ note: Notification) { store.stop() }
    @objc private func waking(_ note: Notification) { store.start() }

    func applicationDidBecomeActive(_ notification: Notification) {
        if settingsWindow?.isVisible == true { store.login.reload() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyEvents { NSEvent.removeMonitor(keyEvents) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        store.stop()
    }

    @objc private func toggle() {
        activityRequest = nil
        if closeState == .reopening || (closeState == .idle && panel.isShown) {
            dismissPanel()
        } else {
            store.activityFailure = false
            showPanel()
        }
    }

    private func dismissPanel() {
        if closeState == .idle { panel.performClose(nil) }
        else { closeState = .closing }
    }

    private func showPanel() {
        // AppKit can still report isShown while the old popover is closing.
        guard closeState == .idle else {
            closeState = .reopening
            return
        }
        guard !panel.isShown, let button = statusItem.button else { return }
        let actions = PanelActions(
            activity: { [weak self] in self?.showActivity() },
            settings: { [weak self] in self?.showSettings() },
            about: { [weak self] in
                self?.dismissPanel()
                NSApp.activate()
                NSApp.orderFrontStandardAboutPanel(nil)
            },
            quit: { NSApp.terminate(nil) },
            resize: { [weak self] in
                Task { @MainActor in
                    guard let self, self.panel.isShown else { return }
                    self.resizePanel()
                }
            }
        )
        let screen = button.window?.screen ?? NSScreen.main
        let host = PanelController(store: store, actions: actions,
                                   maxHeight: PanelLayout.heightLimit(visibleHeight: screen?.visibleFrame.height))
        panel.contentViewController = host
        resizePanel()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updatePanelHeight()
    }

    private func updatePanelHeight() {
        guard panel.isShown, closeState == .idle, let host = panelHost,
              let screen = host.view.window?.screen ?? statusItem.button?.window?.screen else { return }
        host.updateHeightLimit(PanelLayout.heightLimit(visibleHeight: screen.visibleFrame.height))
    }

    private func resizePanel() {
        guard let host = panelHost else { return }
        let size = host.panelFittingSize
        if panel.contentSize != size { panel.contentSize = size }
    }

    func popoverDidShow(_ notification: Notification) {
        guard let shown = notification.object as? NSPopover, shown === panel,
              shown.isShown, closeState == .idle else { return }
        updatePanelHeight()
        store.setVisible(true)
    }

    func popoverWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPopover, closing === panel else { return }
        closeState = .closing
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === panel, !closed.isShown else { return }
        store.setVisible(false)
        panel.contentViewController = nil
        replaceClosedPopover()
        let reopen = closeState == .reopening
        closeState = .idle
        if reopen { showPanel() }
    }

    // The previously shown popover can keep backing resources after detaching
    // its controller. The replacement has no view or window until next show.
    private func replaceClosedPopover() {
        let replacement = NSPopover()
        replacement.behavior = panel.behavior
        replacement.appearance = panel.appearance
        replacement.delegate = self
        panel.delegate = nil
        panel = replacement
    }

    private func applyAppearance() {
        let appearance: NSAppearance? = switch store.preferences.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        settingsWindow?.appearance = appearance
        panel.appearance = appearance
    }

    private func showSettings() {
        activityRequest = nil
        dismissPanel()
        store.login.reload()
        if settingsWindow == nil {
            let controller = SettingsController(store: store)
            // A menu-bar app can lose activation when its popover closes.
            // Let the settings panel take keyboard focus independently.
            let window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 370),
                styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            window.hidesOnDeactivate = false
            window.contentViewController = controller
            window.title = "监视器设置"
            window.isReleasedWhenClosed = false
            window.delegate = self
            if let origin = settingsOrigin,
               NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSRect(origin: origin, size: window.frame.size)) }) {
                window.setFrameOrigin(origin)
            } else {
                window.center()
            }
            controller.scrollOffset = settingsScrollOffset
            settingsWindow = window
            applyAppearance()
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Returning from System Settings need not activate an accessory app.
        if !NSApp.isActive, let window = notification.object as? NSWindow, window === settingsWindow {
            store.login.reload()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow {
            settingsOrigin = window.frame.origin
            settingsScrollOffset = (window.contentViewController as? SettingsController)?.scrollOffset ?? 0
            settingsWindow = nil
        }
    }

    private func showActivity() {
        let request = UUID()
        activityRequest = request
        dismissPanel()
        Task {
            do {
                let workspace = NSWorkspace.shared
                guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.createsNewApplicationInstance = false
                _ = try await workspace.openApplication(at: url, configuration: config)
            } catch {
                // A later menu-bar click or settings action supersedes this request.
                guard activityRequest == request else { return }
                store.activityFailure = true
                showPanel()
            }
            if activityRequest == request { activityRequest = nil }
        }
    }
}
