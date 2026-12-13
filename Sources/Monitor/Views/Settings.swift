import AppKit
import Observation

@MainActor
final class SettingsController: NSViewController {
    private let store: MonitorStore
    private let document = ColumnDocument(columnWidth: 420)
    private lazy var scroll = makeScrollView(document: document)
    private let general = SettingsGroup()
    private let disks = SettingsGroup()
    private let loginSwitch = NSSwitch()
    private let interval = NSPopUpButton()
    private let theme = NSPopUpButton()
    private let diskTitle = NSTextField(labelWithString: "显示的磁盘")
    private let details = TopDownView()
    private var diskRows: [DiskRow] = []
    private var diskStatus: DiskStatus?
    private var loginHeight: CGFloat = 40

    var scrollOffset: CGFloat {
        get { scroll.contentView.bounds.minY }
        set {
            let limit = max(0, document.frame.height - scroll.contentSize.height)
            document.scroll(NSPoint(x: 0, y: min(limit, max(0, newValue))))
        }
    }

    init(store: MonitorStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = TopDownView(frame: NSRect(x: 0, y: 0, width: 460, height: 370))
        view = root
        scroll.frame = root.bounds
        scroll.autoresizingMask = [.width, .height]
        root.addSubview(scroll)
        document.label(store.preview ? "通用 · 模拟数据" : "通用",
                       NSRect(x: document.inset, y: 13, width: 400, height: 20), size: 13, weight: .semibold)
        document.addSubview(general)
        general.label("登录时自动启动", NSRect(x: 12, y: 0, width: 250, height: 40), size: 13)
        configure(loginSwitch, name: "登录时自动启动", action: #selector(toggleLogin))
        general.addSubview(details)
        general.addSubview(loginSwitch)
        let prefs = store.preferences
        addPicker(interval, label: "面板刷新间隔", choices: Preferences.intervals.map { "\($0) 秒" },
                  selection: Preferences.intervals.firstIndex(of: prefs.interval), action: #selector(setInterval))
        addPicker(theme, label: "外观", choices: Theme.allCases.map(\.rawValue),
                  selection: Theme.allCases.firstIndex(of: prefs.theme), action: #selector(setTheme))
        diskTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        document.addSubview(diskTitle)
        document.addSubview(disks)
        observeDisks()
        observeLogin()
    }

    private func configure(_ control: NSSwitch, name: String, action: Selector) {
        control.target = self
        control.action = action
        control.setAccessibilityLabel(name)
        control.sizeToFit()
        control.frame.origin = NSPoint(x: 406 - control.frame.width, y: round((40 - control.frame.height) / 2))
    }

    private func addPicker(_ picker: NSPopUpButton, label: String, choices: [String],
                           selection: Int?, action: Selector) {
        picker.addItems(withTitles: choices)
        if let selection { picker.selectItem(at: selection) }
        picker.target = self
        picker.action = action
        picker.setAccessibilityLabel(label)
        let row = TopDownView(frame: NSRect(x: 0, y: 0, width: 420, height: 40))
        row.label(label, NSRect(x: 12, y: 0, width: 230, height: 40), size: 13)
        picker.frame = NSRect(x: 270, y: 6, width: 140, height: 28)
        row.addSubview(picker)
        general.addSubview(row)
    }

    private func arrange() {
        general.frame = NSRect(x: document.inset, y: 40, width: 420, height: loginHeight + 80)
        general.separators = [loginHeight, loginHeight + 40]
        interval.superview?.frame.origin.y = loginHeight
        theme.superview?.frame.origin.y = loginHeight + 40
        diskTitle.frame = NSRect(x: document.inset, y: general.frame.maxY + 20, width: 400, height: 20)
        disks.frame = NSRect(x: document.inset, y: diskTitle.frame.maxY + 5,
                             width: 420, height: CGFloat(max(1, diskRows.count)) * 40)
        document.frame.size.height = disks.frame.maxY + 20
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func observeLogin() {
        let model = store.login
        let (status, busy, failure) = withObservationTracking {
            (model.status, model.busy, model.failureMessage)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeLogin() }
        }
        loginSwitch.state = status == .enabled ? .on : .off
        loginSwitch.isHidden = status == .pending || status == .notFound
        loginSwitch.isEnabled = !busy && status != .unavailable && status != .notFound
        details.subviews = []
        details.frame = NSRect(x: 0, y: 0, width: 420, height: 0)
        func actionButton(_ title: String, x: CGFloat, y: CGFloat, action: Selector) {
            let button = NSButton(title: title, target: self, action: action)
            button.isBordered = false
            button.font = .systemFont(ofSize: 12)
            button.contentTintColor = .linkColor
            button.isEnabled = !busy
            button.sizeToFit()
            button.frame.origin = NSPoint(x: x, y: y)
            details.addSubview(button)
        }
        loginHeight = 40
        if status == .pending {
            actionButton("取消注册", x: 347, y: 11, action: #selector(cancelLogin))
            details.label("等待系统批准", NSRect(x: 12, y: 38, width: 105, height: 20), size: 12, secondary: true)
            actionButton("打开登录项设置…", x: 132, y: 39, action: #selector(systemSettings))
            loginHeight += 28
        }
        if status == .notFound {
            actionButton("尝试开启", x: 347, y: 11, action: #selector(tryEnableLogin))
        }
        let needsSettings = status == .notFound || status == .unavailable
        if failure != nil || needsSettings {
            let title = failure ?? (status == .notFound ? "系统未找到此登录项" : "暂时无法读取登录项")
            details.label(title, NSRect(x: 12, y: loginHeight - 2, width: 170, height: 20), size: 12, secondary: true)
            if needsSettings {
                actionButton("打开登录项设置…", x: 190, y: loginHeight - 1, action: #selector(systemSettings))
            }
            actionButton("重新读取", x: 337, y: loginHeight - 1, action: #selector(reloadLogin))
            loginHeight += 28
        }
        details.frame.size.height = loginHeight
        details.isHidden = details.subviews.isEmpty
        arrange()
    }

    // Free-space refreshes must not replace focused switches.
    private final class VolumeSwitch: NSSwitch {
        var volumeID: String?
    }

    private enum DiskStatus { case unavailable, empty, ready }

    private func observeDisks() {
        let (volumes, failed) = withObservationTracking {
            (store.volumes, store.volumeFailure)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeDisks() }
        }
        let rows = failed ? [] : DiskRow.rows(for: volumes)
        let status: DiskStatus = failed ? .unavailable : rows.isEmpty ? .empty : .ready
        if rows == diskRows && diskStatus == status {
            // A disconnect and remount can coalesce into one observation.
            // Even identical rows can have a new session-only selection.
            let switches = disks.subviews.lazy.compactMap { $0 as? VolumeSwitch }
            for (volume, toggle) in zip(volumes, switches) where !volume.persistent {
                let state: NSControl.StateValue = store.preferences.shows(volume) ? .on : .off
                if toggle.state != state { toggle.state = state }
            }
            return
        }
        diskRows = rows
        diskStatus = status
        disks.subviews = []
        disks.separators = rows.indices.dropFirst().map { CGFloat($0 * 40) }
        switch status {
        case .unavailable:
            let button = NSButton(title: "重新读取磁盘", target: self, action: #selector(refresh))
            button.frame = NSRect(x: 8, y: 6, width: 130, height: 28)
            disks.addSubview(button)
        case .empty:
            disks.label("暂无可显示的磁盘", NSRect(x: 12, y: 0, width: 390, height: 40), size: 13, secondary: true)
        case .ready:
            for (index, volume) in volumes.enumerated() {
                let y = CGFloat(index * 40)
                disks.symbol(volume.path == "/" ? "internaldrive" : "externaldrive", x: 14, centerY: y + 20)
                let label = disks.label(rows[index].title, NSRect(x: 42, y: y, width: 305, height: 40), size: 13)
                label.toolTip = "\(volume.name)  \(volume.path)"
                let toggle = VolumeSwitch()
                configure(toggle, name: rows[index].title, action: #selector(toggleDisk(_:)))
                toggle.volumeID = volume.id
                toggle.state = store.preferences.shows(volume) ? .on : .off
                toggle.frame.origin.y += y
                disks.addSubview(toggle)
            }
        }
        arrange()
    }

    @objc private func toggleLogin() {
        let enabled = loginSwitch.state == .on
        Task { [model = store.login] in await model.apply(enabled) }
    }
    @objc private func tryEnableLogin() { Task { [model = store.login] in await model.apply(true) } }
    @objc private func cancelLogin() { Task { [model = store.login] in await model.apply(false) } }
    @objc private func systemSettings() { store.login.openSettings() }
    @objc private func reloadLogin() { store.login.reload() }
    @objc private func refresh() { store.refreshVolumes() }
    @objc private func toggleDisk(_ sender: VolumeSwitch) {
        guard let volume = store.volumes.first(where: { $0.id == sender.volumeID }) else { return }
        store.preferences.show(volume, sender.state == .on)
    }
    @objc private func setInterval() {
        let index = interval.indexOfSelectedItem
        guard Preferences.intervals.indices.contains(index) else { return }
        store.preferences.interval = Preferences.intervals[index]
    }
    @objc private func setTheme() {
        let index = theme.indexOfSelectedItem
        guard Theme.allCases.indices.contains(index) else { return }
        store.preferences.theme = Theme.allCases[index]
    }
}

private final class SettingsGroup: TopDownView {
    var separators: [CGFloat] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        for y in separators {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 14, y: y))
            line.line(to: NSPoint(x: bounds.width - 14, y: y))
            line.lineWidth = 0.5
            line.stroke()
        }
    }
}
