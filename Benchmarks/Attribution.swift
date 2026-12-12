// Diagnostic-only. Use separate processes so first use of AppKit is comparable.
@MainActor
private final class Attribution {
    private weak var oldPopover: NSPopover?
    private weak var oldHost: NSViewController?
    private weak var oldWindow: NSWindow?
    private let views = NSHashTable<NSView>.weakObjects()
    private var detached: PanelController?

    private func track(_ view: NSView) {
        views.add(view)
        for child in view.subviews { track(child) }
    }

    private func open(_ app: AppDelegate, _ mode: String) {
        app.panel.behavior = .applicationDefined
        switch mode {
        case "empty":
            guard let button = app.statusItem.button else { return }
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 419))
            app.panel.contentViewController = controller
            app.panel.contentSize = controller.view.frame.size
            app.panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            controller.view.window?.makeKey()
        case "detached":
            let host = PanelController(store: app.store, actions: PanelActions(), maxHeight: 610)
            host.view.setFrameSize(host.panelFittingSize)
            host.view.layoutSubtreeIfNeeded()
            detached = host
            app.store.setVisible(true)
        default:
            app.showPanel()
        }
    }

    private func capture(_ app: AppDelegate, detachedOnly: Bool) -> Bool {
        guard let host = detached ?? app.panel.contentViewController,
              host.view.frame.size == NSSize(width: 320, height: 419) else { return false }
        if detachedOnly {
            guard !app.panel.isShown, host.view.window == nil else { return false }
        } else {
            guard app.panel.isShown, host.view.window?.occlusionState.contains(.visible) == true else { return false }
            oldPopover = app.panel
            oldWindow = host.view.window
        }
        oldHost = host
        views.removeAllObjects()
        track(host.view)
        return true
    }

    private func close(_ app: AppDelegate) {
        if detached != nil {
            detached = nil
            app.store.setVisible(false)
        } else {
            app.panel.close()
        }
    }

    func run(_ app: AppDelegate) async throws {
        let mode = Bundle.main.object(forInfoDictionaryKey: "ProbeMode") as! String
        let url = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("attribution-\(mode)-\(UUID().uuidString).csv")
        var log = "mode,cycle,stage,seconds,footprint,heap,graphics,purgeable,peak,internal,compressed,blocks,allocated,malloc_dirty,untagged_dirty,other_dirty,popover,host,window,views,points,span_s\n"
        let start = ProcessInfo.processInfo.systemUptime
        var cycle = 0
        var pending = "before"
        defer {
            if !log.hasSuffix("# complete\n") { log += "# incomplete \(cycle) \(pending)\n" }
            try? log.write(to: url, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
        func record(_ stage: String, _ sample: ProcessSample) throws {
            let vm = sample.vm
            let history = app.store.history
            let span = history.time - (history.points.first?.time ?? history.time)
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            log += "\(mode),\(cycle),\(stage),\(sample.time-start),\(sample.footprint),\(sample.heap),\(vm.ledger_tag_graphics_footprint),\(vm.ledger_purgeable_nonvolatile),\(vm.ledger_phys_footprint_peak),\(vm.internal),\(vm.compressed),"
            if stage == "openingPeak" {
                // Only process counters were read in the high-frequency loop.
                log += String(repeating: ",", count: 10) + "\n"
                return
            }
            guard let tags = dirtyPages() else { throw ProbeError.counters }
            var heap: UInt64 = 0
            var other: UInt64 = 0
            for (tag, bytes) in tags {
                switch tag {
                case 0: break
                case 1...4, 6...9, 11...13: heap += bytes
                default: other += bytes
                }
            }
            log += "\(stats.blocks_in_use),\(stats.size_allocated),\(heap),\(tags[0, default: 0]),\(other),\(oldPopover != nil ? 1 : 0),\(oldHost != nil ? 1 : 0),\(oldWindow != nil ? 1 : 0),\(views.allObjects.count),\(history.points.count),\(span)\n"
        }
        func intact(_ prior: [Double]) -> Bool {
            let history = app.store.history
            let required = prior.filter { history.time - $0 <= CPUHistory.duration }
            return !required.isEmpty && history.points.map(\.time).starts(with: required)
        }
        try Data().write(to: url, options: .withoutOverwriting)
        try await Task.sleep(for: .seconds(9))
        guard !app.panel.isShown, app.store.visibleVolumes.count == 2,
              app.store.preferences.interval == 1 else { return }
        _ = dirtyPages()
        try record("before", ProcessSample())
        for n in 1...2 {
            cycle = n
            pending = "open"
            let prior = app.store.history.points.map(\.time)
            open(app, mode)
            var peak = try ProcessSample()
            for _ in 0..<75 {
                try await Task.sleep(for: .milliseconds(16))
                let sample = try ProcessSample()
                if sample.footprint > peak.footprint { peak = sample }
            }
            try await Task.sleep(for: .seconds(2))
            guard capture(app, detachedOnly: mode == "detached"), intact(prior) else { return }
            try record("openingPeak", peak)
            try record("shown", ProcessSample())
            pending = "close"
            let previous = app.store.history.points.map(\.time)
            close(app)
            try await Task.sleep(for: .seconds(7))
            guard !app.panel.isShown, app.panelHost == nil, app.settingsWindow == nil,
                  intact(previous) else { return }
            try record("closed", ProcessSample())
            try await Task.sleep(for: .seconds(13))
            guard intact(previous) else { return }
            try record("settled", ProcessSample())
            try log.write(to: url, atomically: true, encoding: .utf8)
        }
        pending = "later"
        try await Task.sleep(for: .seconds(15))
        guard let first = app.store.history.points.first, app.store.history.time - first.time >= 55 else { return }
        try record("later", ProcessSample())
        log += "# complete\n"
    }
}

// Only aggregate dirtied bytes by VM tag. Never store addresses or memory contents.
private func dirtyPages() -> [UInt32:UInt64]? {
    var result: [UInt32:UInt64] = [:]
    var address: mach_vm_address_t = 0
    var depth: natural_t = 0
    while true {
        var region = vm_region_submap_info_data_64_t()
        var size: mach_vm_size_t = 0
        let capacity = MemoryLayout.size(ofValue: region) / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &region) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                mach_vm_region_recurse(mach_task_self_, &address, &size, &depth, $0, &count)
            }
        }
        if status == KERN_INVALID_ADDRESS { return result }
        guard status == KERN_SUCCESS, size > 0 else { return nil }
        if region.is_submap != 0 {
            depth += 1
            continue
        }
        if region.pages_dirtied > 0 {
            result[region.user_tag, default: 0] += UInt64(region.pages_dirtied) * UInt64(getpagesize())
        }
        guard address <= UInt64.max - size else { return result }
        address += size
    }
}
