import AppKit
import Observation
import Testing
@testable import Monitor

@MainActor private func panel(_ store: MonitorStore, height: CGFloat = 610) -> PanelController {
    let host = PanelController(store: store, actions: PanelActions(), maxHeight: height)
    _ = host.view
    return host
}

@MainActor @Test func panelFitsVisibleSections() throws {
    let store = MonitorStore(preview: true)
    let both = panel(store).panelFittingSize
    #expect(both.width == 320)
    #expect(both.height > 300 && both.height < 610)
    #expect(panel(store, height: 240).panelFittingSize.height == 240)
    #expect(panel(store, height: both.height - 1).panelFittingSize.height == both.height - 1)
    store.preferences.show(try #require(store.volumes.first), false)
    let one = panel(store).panelFittingSize
    #expect(one.height < both.height)
    store.preferences.show(try #require(store.visibleVolumes.first), false)
    let none = panel(store).panelFittingSize
    #expect(none.height < one.height)
    store.activityFailure = true
    #expect(panel(store).panelFittingSize.height > none.height)
    #expect(panel(store, height: 240).panelFittingSize.height == 240)
}

@MainActor @Test func firstOpenFitsTargetDisplay() throws {
    let store = MonitorStore(preview: true)
    let initial = panel(store).panelFittingSize
    for scale: CGFloat in [1, 2] {
        for show in [true, false, true] {
            for volume in store.volumes { store.preferences.show(volume, show) }
            let controller = panel(store)
            let document = try #require(controller.view.subviews.first as? TopDownView)
            let footer = try #require(controller.view.subviews.last)
            #expect(document.enclosingScrollView == nil)
            #expect(ceil(document.frame.height * scale) <= floor(footer.frame.minY * scale))
            #expect(document.frame.maxY == footer.frame.minY)
            if show { #expect(controller.panelFittingSize == initial) }
            else { #expect(controller.panelFittingSize.height < initial.height) }
        }
        let short = panel(store, height: 270)
        let scroll = try #require(short.view.subviews.first as? NSScrollView)
        #expect(short.panelFittingSize.height == 270)
        #expect(scroll.hasVerticalScroller)
        #expect(scroll.verticalScroller is SlimScroller)
        #expect(scroll.contentSize.height < (scroll.documentView?.frame.height ?? 0))
        #expect(scroll.frame.maxY == short.view.subviews.last?.frame.minY)
    }
}

@MainActor @Test func recreatedPanelKeepsHistoryAndLayout() {
    let store = MonitorStore(preview: true)
    let history = store.history.points.map(\.time)
    #expect(!history.isEmpty)
    let size = panel(store).panelFittingSize
    for _ in 0..<6 {
        weak var released: PanelController?
        autoreleasepool {
            let controller = panel(store)
            released = controller
            store.setVisible(true)
            #expect(controller.panelFittingSize == size)
            store.setVisible(false)
        }
        #expect(released == nil)
        #expect(store.history.points.map(\.time) == history)
    }
}

@MainActor @Test func openPanelRespondsToDiskChanges() async throws {
    let store = MonitorStore(preview: true)
    let controller = panel(store, height: 340)
    let scroll = try #require(controller.view.subviews.first as? NSScrollView)
    let document = try #require(scroll.documentView)
    let footer = try #require(controller.view.subviews.last)
    let history = store.history.points.map(\.time)
    for show in [false, true, false, true] {
        for volume in store.volumes { store.preferences.show(volume, show) }
        for _ in 0..<20 where (document.enclosingScrollView != nil) != show { await Task.yield() }
        if show {
            let active = try #require(controller.view.subviews.first as? NSScrollView)
            #expect(active.documentView === document)
            #expect(active.hasVerticalScroller)
            #expect(active.verticalScroller is SlimScroller)
            #expect(active.contentView.bounds.minY == 0)
        } else {
            #expect(document.superview === controller.view)
            #expect(document.enclosingScrollView == nil)
            #expect(document.frame.origin == .zero)
        }
        #expect(controller.view.subviews.count == 2)
        #expect(controller.view.subviews.last === footer)
        #expect(controller.panelFittingSize.height == (show ? 340 : 289))
        #expect(store.history.points.map(\.time) == history)
    }
}

@MainActor @Test func errorFooterOnlyScrollsWhenNeeded() async throws {
    let store = MonitorStore(preview: true)
    let controller = panel(store, height: 419)
    let document = try #require(controller.view.subviews.first as? TopDownView)
    let footer = try #require(controller.view.subviews.last)
    let buttons = footer.subviews.compactMap { $0 as? NSButton }
    #expect(!buttons.isEmpty)
    for failed in [true, false, true, false] {
        store.activityFailure = failed
        for _ in 0..<20 where (document.enclosingScrollView != nil) != failed { await Task.yield() }
        #expect(controller.panelFittingSize.height == 419)
        #expect(footer.frame.minY == (failed ? 349 : 370))
        #expect(footer.subviews.compactMap { $0 as? NSButton } == buttons)
        if failed {
            let scroll = try #require(document.enclosingScrollView)
            #expect(scroll.frame.maxY == footer.frame.minY)
            document.scroll(NSPoint(x: 0, y: 20))
            #expect(scroll.contentView.bounds.minY > 0)
        } else {
            #expect(document.superview === controller.view)
            #expect(document.frame.origin == .zero)
            #expect(document.frame.maxY == footer.frame.minY)
        }
    }
}

@MainActor @Test func settingsReflectLoginWithoutChangingIt() async throws {
    let service = MockLoginService()
    let store = MonitorStore(preview: true, loginService: service)
    weak var prior: SettingsController?
    do {
        let controller = SettingsController(store: store)
        prior = controller
        let scroll = try #require(controller.view.subviews.first as? NSScrollView)
        let document = try #require(scroll.documentView)
        let toggles = document.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSSwitch }
        #expect(toggles.count == 1 + store.volumes.count)
        let login = try #require(toggles.first)
        for status in [LoginStatus.notFound, .enabled, .pending, .unavailable, .disabled] {
            service.status = status
            store.login.reload()
            try await Task.sleep(for: .milliseconds(10))
            #expect(login.isHidden == (status == .pending || status == .notFound))
            #expect((login.state == .on) == (status == .enabled))
            #expect(login.isEnabled == (status != .unavailable && status != .notFound))
            #expect(service.status == status)
        }
        withExtendedLifetime(controller) {}
    }
    #expect(prior == nil)
}

@MainActor @Test func missingLoginItemOffersManualRegistration() async throws {
    let service = MockLoginService()
    service.status = .notFound
    let store = MonitorStore(preview: true, loginService: service)
    store.login.reload()
    let controller = SettingsController(store: store)
    defer { withExtendedLifetime(controller) {} }
    let scroll = try #require(controller.view.subviews.first as? NSScrollView)
    let document = try #require(scroll.documentView)
    let general = try #require(document.subviews.first { $0.subviews.contains { $0 is NSSwitch } })
    let login = try #require(general.subviews.compactMap { $0 as? NSSwitch }.first)
    func buttons() -> [NSButton] {
        general.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
            .filter { !($0 is NSPopUpButton) }
    }
    func checkActions(_ titles: [String]) async throws {
        // Observation updates the controls on the next main-actor turn.
        for _ in 0..<50 {
            if buttons().map(\.title) == titles { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let actions = buttons()
        #expect(actions.map(\.title) == titles)
        for action in actions {
            // Depending on AppKit, the button or its cell exposes the action.
            let element: NSAccessibilityProtocol = action.isAccessibilityElement()
                ? action : try #require(action.cell)
            #expect(element.isAccessibilityElement())
            #expect(element.accessibilityRole() == .button)
            #expect(element.accessibilityTitle() == action.title)
            #expect(action.isEnabled && !action.isHiddenOrHasHiddenAncestor)
            let container = try #require(action.superview)
            #expect(container.bounds.contains(action.frame))
            #expect(!actions.contains { $0 !== action && action.frame.intersects($0.frame) })
        }
    }
    #expect(login.isHidden && !login.isEnabled)
    #expect(service.status == .notFound)
    try await checkActions(["尝试开启", "打开登录项设置…", "重新读取"])
    let enable = try #require(buttons().first)
    enable.performClick(nil)
    try await checkActions(["取消注册", "打开登录项设置…"])
    #expect(store.login.status == .pending && !store.login.failed)
    service.fail = true
    await store.login.apply(false)
    try await checkActions(["取消注册", "打开登录项设置…", "重新读取"])
    #expect(store.login.status == .pending && store.login.failed)
}

@Test func plotKeepsGapsAndIsolatedPoints() {
    var history = CPUHistory()
    let size = CGSize(width: 240, height: 52)
    let empty = HistoryPaths(history, size: size)
    #expect(empty.line.isEmpty && empty.area.isEmpty && empty.dots.isEmpty)
    func ticks(_ n: UInt64) -> Ticks { Ticks(user: n, system: 0, idle: n, nice: 0) }
    history.record(ticks(0), at: 0)
    history.record(ticks(1), at: 1)
    history.record(ticks(2), at: 4)
    history.record(nil, at: 6)
    history.record(ticks(3), at: 7)
    history.record(ticks(4), at: 10)
    let paths = HistoryPaths(history, size: size)
    #expect(paths.line.boundingBoxOfPath == CGRect(x: 204, y: 26, width: 12, height: 0))
    #expect(paths.area.contains(CGPoint(x: 210, y: 40)))
    #expect(!paths.area.contains(CGPoint(x: 226, y: 40)))
    #expect(paths.dots.boundingBoxOfPath == CGRect(x: 238, y: 24, width: 4, height: 4))
    history.record(ticks(5), at: 11)
    let twoSegments = HistoryPaths(history, size: size)
    #expect(twoSegments.dots.isEmpty)
    #expect(!twoSegments.area.contains(CGPoint(x: 226, y: 40)))
    #expect(twoSegments.area.contains(CGPoint(x: 238, y: 40)))
}

@Test func panelBoundsForManyDisksAndFailures() {
    for height: CGFloat in [180, 270, 419, 610] {
        for count in [0, 1, 2, 16, 64] {
            for activity in [false, true] {
                let layout = PanelLayout(volumes: count, volumeFailure: false,
                                         activityFailure: activity, maxHeight: height)
                #expect(layout.size.height <= height)
                #expect(layout.size.width == 320)
                #expect(layout.viewportHeight > 0)
                #expect(layout.viewportHeight + layout.footerHeight == layout.size.height)
                if count >= 16 { #expect(layout.scrolls) }
                let failed = PanelLayout(volumes: count, volumeFailure: true,
                                         activityFailure: activity, maxHeight: height)
                #expect(failed.bodyHeight > 240)
                #expect(failed.size.height <= height)
                #expect(failed.footerHeight == layout.footerHeight)
            }
        }
    }
}

@MainActor @Test func settingsRebuildRestoresSelections() throws {
    let store = MonitorStore(preview: true)
    let volume = try #require(store.volumes.first)
    store.preferences.show(volume, false)
    store.preferences.theme = .dark
    store.preferences.interval = 5
    for _ in 0..<2 {
        let controller = SettingsController(store: store)
        let scroll = try #require(controller.view.subviews.first as? NSScrollView)
        let document = try #require(scroll.documentView)
        let controls = document.subviews.flatMap { $0.subviews }
        let pickers = controls.flatMap { $0.subviews }.compactMap { $0 as? NSPopUpButton }
        #expect(pickers.map(\.titleOfSelectedItem) == ["5 秒", Theme.dark.rawValue])
        let switches = controls.compactMap { $0 as? NSSwitch }
        #expect(switches.map(\.state) == [.off, .off, .on])
        #expect(scroll.verticalScroller is SlimScroller)
        controller.scrollOffset = 1000
        #expect(controller.scrollOffset == 0)
    }
}

@MainActor @Test func footerOpensSettingsByClickWithoutShortcut() throws {
    var settingsCount = 0
    var activityCount = 0
    let actions = PanelActions(activity: { activityCount += 1 }, settings: { settingsCount += 1 })
    let controller = PanelController(store: MonitorStore(preview: true), actions: actions, maxHeight: 240)
    let buttons = controller.view.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
    let gear = try #require(buttons.first { $0.toolTip == "设置" })
    let more = try #require(buttons.first { $0.toolTip == "更多" })
    #expect(!gear.frame.intersects(more.frame))
    #expect(gear.nextKeyView === more)
    #expect(gear.keyEquivalent.isEmpty)
    let delegate = AppDelegate(preview: true)
    for comma in [",", "，"] {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: 0, windowNumber: 0, context: nil,
                                                characters: comma, charactersIgnoringModifiers: comma,
                                                isARepeat: false, keyCode: 43))
        #expect(delegate.handleKeyDown(event) === event)
        #expect(!gear.performKeyEquivalent(with: event))
    }
    #expect(settingsCount == 0)
    gear.performClick(nil)
    #expect(settingsCount == 1)
    let activity = try #require(buttons.first { $0.title == "打开活动监视器" })
    activity.performClick(nil)
    #expect(activityCount == 1)
    #expect(buttons.count == 3)
}

@MainActor @Test func repeatLaunchIsIgnored() {
    let delegate = AppDelegate(preview: true)
    for visible in [false, true, false] {
        #expect(!delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: visible))
    }
}

@MainActor @Test func capacityRefreshPreservesRowsAndScroll() async throws {
    let store = MonitorStore(preview: true)
    let controller = panel(store, height: 340)
    let scroll = try #require(controller.view.subviews.first as? NSScrollView)
    let document = try #require(scroll.documentView)
    let storage = try #require(document.subviews.last)
    let name = try #require(storage.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "workspace" })
    let bar = try #require(storage.subviews.last as? Meter)
    let settings = SettingsController(store: store)
    let settingsScroll = try #require(settings.view.subviews.first as? NSScrollView)
    let disks = try #require(settingsScroll.documentView?.subviews.last)
    let toggle = try #require(disks.subviews.last as? NSSwitch)
    document.scroll(NSPoint(x: 0, y: 25))
    let offset = scroll.contentView.bounds.minY
    #expect(offset > 0)
    var volumes = store.volumes
    let old = volumes[1]
    volumes[1] = Volume(id: old.id, path: old.path, name: old.name, capacity: old.capacity, available: 1_000_000_000)
    store.acceptVolumes(volumes)
    for _ in 0..<20 where bar.fraction != volumes[1].fraction { await Task.yield() }
    #expect(name.superview === storage)
    #expect(bar.superview === storage)
    #expect(bar.fraction == volumes[1].fraction)
    #expect(disks.subviews.last === toggle)
    #expect(scroll.contentView.bounds.minY == offset)
    let amount = try #require(storage.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "1.0 GB 可用" })
    #expect(amount.accessibilityLabel() == "workspace")
    #expect(amount.accessibilityValue() == "1.0 GB 可用")
    #expect(name.frame.maxX < amount.frame.minX)
}

@MainActor @Test func matchingVolumeNamesAndFailureRecovery() async throws {
    let store = MonitorStore(preview: true)
    let name = String(repeating: "备份", count: 30)
    let volumes = ["/Volumes/Backup", "/Volumes/Backup 1"].enumerated().map { index, path in
        Volume(id: "uuid:test-\(index)", path: path, name: name, capacity: 100, available: 20)
    }
    store.acceptVolumes(volumes)
    let controller = panel(store)
    let document = try #require(controller.view.subviews.first as? TopDownView)
    let storage = try #require(document.subviews.last)
    let labels = storage.subviews.compactMap { $0 as? NSTextField }.filter { $0.toolTip != nil }
    #expect(Set(labels.map(\.stringValue)).count == 2)
    #expect(labels.allSatisfy { $0.lineBreakMode == .byTruncatingMiddle })
    let settings = SettingsController(store: store)
    let settingsScroll = try #require(settings.view.subviews.first as? NSScrollView)
    let disks = try #require(settingsScroll.documentView?.subviews.last)
    let toggles = disks.subviews.compactMap { $0 as? NSSwitch }
    #expect(Set(toggles.compactMap { $0.accessibilityLabel() }).count == 2)
    let first = try #require(toggles.first)
    first.state = .off
    _ = first.sendAction(first.action, to: first.target)
    #expect(store.visibleVolumes == [volumes[1]])
    store.acceptVolumes(nil)
    for _ in 0..<20 where controller.panelFittingSize.height != 361 { await Task.yield() }
    #expect(store.volumeFailure)
    #expect(controller.panelFittingSize.height == 361)
    store.acceptVolumes(volumes)
    for _ in 0..<20 where controller.panelFittingSize.height != 377 { await Task.yield() }
    #expect(!store.volumeFailure)
    #expect(store.visibleVolumes == [volumes[1]])
    #expect(controller.panelFittingSize.height == 377)
    #expect(document.enclosingScrollView == nil)
}

@MainActor @Test func identicalDiskReadIsSilent() {
    let store = MonitorStore(preview: true)
    _ = withObservationTracking {
        (store.visibleVolumes, store.volumeFailure)
    } onChange: {
        Issue.record("重复的磁盘快照触发了刷新")
    }
    store.acceptVolumes(store.volumes)
}

@MainActor @Test func removingExtraDisksResetsScrolling() async throws {
    let store = MonitorStore(preview: true)
    let original = store.volumes
    store.acceptVolumes(original + (3...16).map { n in
        Volume(id: "demo:\(n)", path: "/Volumes/Example-\(n)", name: "备份 \(n)", capacity: 100, available: 30)
    })
    let controller = panel(store)
    let scroll = try #require(controller.view.subviews.first as? NSScrollView)
    let document = try #require(scroll.documentView)
    let settings = SettingsController(store: store)
    _ = settings.view
    settings.scrollOffset = 1000
    document.scroll(NSPoint(x: 0, y: 250))
    #expect(scroll.hasVerticalScroller && scroll.verticalScroller is SlimScroller)
    #expect(scroll.contentView.bounds.minY > 0)
    #expect(settings.scrollOffset > 0)
    let previousHeight = document.frame.height
    store.acceptVolumes(Array(store.volumes.prefix(8)))
    for _ in 0..<20 where document.frame.height == previousHeight { await Task.yield() }
    #expect(document.frame.height < previousHeight)
    #expect(document.enclosingScrollView === scroll)
    #expect(scroll.contentView.bounds.maxY <= document.frame.height)
    store.acceptVolumes(original)
    for _ in 0..<20 where document.enclosingScrollView != nil || settings.scrollOffset > 0 { await Task.yield() }
    #expect(settings.scrollOffset == 0)
    #expect(scroll.superview == nil && scroll.documentView == nil)
    #expect(document.superview === controller.view)
    #expect(document.frame.origin == .zero)
    #expect(controller.panelFittingSize.height == 419)
}

@MainActor @Test func footerKeyboardLoopSkipsUnavailableActions() throws {
    for height: CGFloat in [270, 610] {
        let host = panel(MonitorStore(preview: true), height: height)
        let footer = try #require(host.view.subviews.last)
        let buttons = footer.subviews.compactMap { $0 as? NSButton }
        let activity = try #require(buttons.first { $0.title == "打开活动监视器" })
        let gear = try #require(buttons.first { $0.accessibilityLabel() == "设置" })
        let more = try #require(buttons.first { $0.accessibilityLabel() == "更多" })
        #expect(buttons.allSatisfy { $0.canBecomeKeyView })
        #expect(activity.nextValidKeyView === gear)
        #expect(gear.nextValidKeyView === more)
        #expect(more.nextValidKeyView === activity)
        #expect(activity.previousValidKeyView === more)
        gear.isEnabled = false
        #expect(activity.nextValidKeyView === more)
        gear.isEnabled = true
        footer.isHidden = true
        #expect(buttons.allSatisfy { !$0.canBecomeKeyView })
    }
}

@MainActor @Test func footerExposesAccessibleActionsInOrder() throws {
    for height: CGFloat in [270, 610] {
        let host = panel(MonitorStore(preview: true), height: height)
        let footer = try #require(host.view.subviews.last)
        // AppKit can expose a button's cell instead of its enclosing view.
        let labels = (footer.accessibilityChildren() ?? []).compactMap { child -> String? in
            guard let item = child as? any NSAccessibilityProtocol,
                  item.accessibilityRole() == .button else { return nil }
            return item.accessibilityLabel() ?? item.accessibilityTitle() ?? ""
        }
        #expect(labels == ["打开活动监视器", "设置", "更多"])
    }
}

@MainActor @Test func accessibleReadingsPairNamesAndValues() throws {
    let store = MonitorStore(preview: true)
    let host = panel(store)
    func fields(_ view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField { return [field] }
        return view.subviews.flatMap { fields($0) }
    }
    let all = fields(host.view)
    let items = all.filter { $0.isAccessibilityElement() }
    for (label, value) in [("CPU 当前使用率，最近 60 秒趋势", "12%"),
                           ("估算已用内存与物理内存总量", Display.memory(store.memory)),
                           ("Macintosh HD", "146 GB 可用"), ("workspace", "496 GB 可用")] {
        let matches = items.filter { $0.accessibilityLabel() == label }
        #expect(matches.count == 1)
        let reading = try #require(matches.first)
        #expect(reading.accessibilityRole() == .staticText)
        #expect(reading.accessibilityValue() == value)
    }
    for text in ["CPU", "最近 60 秒", "内存", "Macintosh HD", "workspace"] {
        let title = try #require(all.first { $0.stringValue == text })
        #expect(!title.isAccessibilityElement())
        #expect(title.cell?.isAccessibilityElement() == false)
    }
}

@MainActor @Test func reopeningWithDifferentVisibleHeightsKeepsHistory() throws {
    let store = MonitorStore(preview: true)
    let initial = store.history.points.map(\.time)
    #expect(!initial.isEmpty)
    let heights: [CGFloat?] = [900, 469, 468.5, 230, 180, nil, 900]
    let expected: [CGFloat] = [419, 419, 418.5, 180, 180, 419, 419]
    for (height, target) in zip(heights, expected) {
        let host = panel(store, height: PanelLayout.heightLimit(visibleHeight: height))
        let footer = try #require(host.view.subviews.last)
        #expect(host.panelFittingSize.height == target)
        #expect(footer.frame.maxY == target)
        #expect((host.view.subviews.first is NSScrollView) == (target < 419))
        #expect(store.history.points.map(\.time) == initial)
    }
}

@MainActor @Test func displayedPanelAdaptsToScreenChangesWithoutReopening() async throws {
    let store = MonitorStore(preview: true)
    let history = store.history.points.map(\.time)
    var resizes = 0
    let host = PanelController(store: store, actions: PanelActions(resize: { resizes += 1 }), maxHeight: 610)
    let document = try #require(host.view.subviews.first)
    let footer = try #require(host.view.subviews.last)
    resizes = 0
    for _ in 0..<3 {
        host.updateHeightLimit(PanelLayout.heightLimit(visibleHeight: 468.5))
        let scroll = try #require(host.view.subviews.first as? NSScrollView)
        #expect(scroll.documentView === document)
        #expect(document.frame.width == scroll.contentSize.width)
        #expect(host.panelFittingSize.height == 418.5)
        host.updateHeightLimit(180)
        #expect(document.enclosingScrollView === scroll)
        #expect(footer.frame.maxY == 180)
        host.updateHeightLimit(180)
        host.updateHeightLimit(419)
        #expect(document.superview === host.view)
        #expect(document.frame.origin == .zero)
        #expect(host.view.subviews.last === footer)
        #expect(footer.frame.maxY == 419)
        #expect(store.history.points.map(\.time) == history)
    }
    #expect(resizes == 9)
    // More room changes the limit even when the current content fits both screens.
    host.updateHeightLimit(610)
    #expect(resizes == 9)
    store.activityFailure = true
    for _ in 0..<20 where host.panelFittingSize.height != 440 { await Task.yield() }
    #expect(host.panelFittingSize.height == 440)
    #expect(resizes == 10)
    #expect(document.enclosingScrollView == nil)
}

@MainActor @Test func rapidRemountResetsTemporarySwitchWithoutReplacingIt() async throws {
    let store = MonitorStore(loginService: MockLoginService())
    let disk = Volume(id: "mount:5:/Volumes/Portable", path: "/Volumes/Portable",
                      name: "Portable", capacity: 100, available: 70)
    store.acceptVolumes([disk])
    store.preferences.show(disk, false)
    let settings = SettingsController(store: store)
    let scroll = try #require(settings.view.subviews.first as? NSScrollView)
    let group = try #require(scroll.documentView?.subviews.last)
    let toggle = try #require(group.subviews.compactMap { $0 as? NSSwitch }.first)
    #expect(toggle.state == .off)
    // Both events can arrive before the observation callback runs.
    store.refreshVolumes(unmountedPath: disk.path)
    store.acceptVolumes([disk])
    for _ in 0..<20 where toggle.state != .on { await Task.yield() }
    #expect(store.visibleVolumes == [disk])
    #expect(toggle.superview === group)
    #expect(toggle.state == .on)
}

@MainActor @Test func verticalScrollingFitsBothSystemScrollerStyles() async throws {
    let store = MonitorStore(preview: true)
    let original = store.volumes
    let volumes = (1...16).map { index in
        Volume(id: "disk-\(index)", path: "/Volumes/外接设备 \(index)",
               name: "外接设备 \(index)", capacity: 100, available: 70)
    }
    store.acceptVolumes(volumes)
    let host = panel(store, height: 270)
    let settings = SettingsController(store: store)
    let body = try #require(host.view.subviews.first as? NSScrollView)
    let list = try #require(settings.view.subviews.first as? NSScrollView)
    let footer = try #require(host.view.subviews.last)
    let fixed = footer.frame
    for scroll in [body, list] {
        let document = try #require(scroll.documentView)
        #expect(document.frame.width == scroll.contentSize.width)
        for style in [NSScroller.Style.legacy, .overlay, .legacy] {
            scroll.scrollerStyle = style
            scroll.layoutSubtreeIfNeeded()
            document.scroll(NSPoint(x: 50, y: 2000))
            #expect(scroll.contentView.bounds.minX == 0)
            #expect(scroll.contentView.bounds.maxY == document.frame.height)
            #expect(document.frame.width == scroll.contentSize.width)
            let column = try #require(document.subviews.last)
            #expect(abs(column.frame.minX - (scroll.contentSize.width - column.frame.maxX)) <= 1)
            #expect(document.subviews.allSatisfy { $0.frame.minX == column.frame.minX })
        }
    }
    #expect(footer.frame == fixed)

    store.acceptVolumes(original)
    for _ in 0..<20 where settings.scrollOffset != 0 || body.documentView?.frame.height != 370 {
        await Task.yield()
    }
    #expect(settings.scrollOffset == 0)
    #expect(list.documentView?.subviews.last?.frame.minX == 20)
    #expect(body.documentView?.subviews.last?.frame.minX == body.documentView?.subviews.first?.frame.minX)
    host.updateHeightLimit(610)
    #expect(host.view.subviews.first?.subviews.allSatisfy { $0.frame.minX == 17 } == true)
    #expect(host.panelFittingSize == NSSize(width: 320, height: 419))
}

@MainActor @Test func longDiskNameLeavesRoomForCapacityAndKeepsFullLabel() throws {
    let store = MonitorStore(preview: true)
    let disk = Volume(id: "large", path: "/Volumes/外接设备 16",
                      name: "外接设备 超长中文磁盘名称 🖥️ — Very Long External Volume 16",
                      capacity: 80_000_000_000_000, available: 68_300_000_000_000)
    store.acceptVolumes([disk])
    let host = panel(store, height: 270)
    let settings = SettingsController(store: store)
    let body = try #require(host.view.subviews.first as? NSScrollView)
    let list = try #require(settings.view.subviews.first as? NSScrollView)
    let labels = try #require(body.documentView?.subviews.last).subviews.compactMap { $0 as? NSTextField }
    let name = try #require(labels.first { $0.stringValue == disk.name })
    let amount = try #require(labels.first { $0.accessibilityLabel() == disk.name })
    #expect(name.fittingSize.width > name.frame.width)
    #expect(name.lineBreakMode == .byTruncatingMiddle)
    #expect(name.toolTip?.contains(disk.path) == true)
    #expect(name.frame.maxX < amount.frame.minX)
    #expect(amount.frame.width >= amount.fittingSize.width)
    #expect(amount.accessibilityValue() == "68.30 TB 可用")
    let switches = try #require(list.documentView?.subviews.last).subviews.compactMap { $0 as? NSSwitch }
    #expect(switches.last?.accessibilityLabel() == disk.name)
}
