import AppKit
import Observation

enum Display {
    static func memory(_ value: MemoryReading?) -> String {
        guard let value, let used = value.used, value.total > 0, used <= value.total else { return "—" }
        let unit = 1_073_741_824.0
        return String(format: "约 %.1f / %.0f GB", Double(used)/unit, Double(value.total)/unit)
    }
    static func swap(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        if bytes > 0 && bytes < 1 << 20 { return "<1 MB" }
        if bytes >= 1 << 30 { return String(format: "%.1f GB", Double(bytes)/1_073_741_824) }
        return "\(bytes / 1_048_576) MB"
    }
    static func available(_ volume: Volume) -> String {
        guard volume.fraction != nil else { return "—" }
        return "\(space(volume.available)) 可用"
    }
    static func space(_ bytes: Int64) -> String {
        if bytes > 0 && bytes < 1_000_000 { return "<1 MB" }
        let gb = Double(bytes)/1e9
        if gb >= 1000 { return String(format: "%.2f TB", gb/1000) }
        if gb >= 10 { return String(format: "%.0f GB", gb) }
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        return "\(bytes / 1_000_000) MB"
    }
}

// Capacity varies independently of the identity and title of each row.
struct DiskRow: Equatable {
    let id: String
    let path: String
    let name: String
    let title: String

    static func rows(for volumes: [Volume]) -> [DiskRow] {
        let groups = Dictionary(grouping: volumes, by: \.name)
        return volumes.map { volume in
            let title: String
            if groups[volume.name]?.count == 1 { title = volume.name }
            else if volume.path == "/" { title = "\(volume.name)（启动盘）" }
            else { title = volume.path }
            return DiskRow(id: volume.id, path: volume.path, name: volume.name, title: title)
        }
    }
}

struct PanelActions {
    var activity: () -> Void = {}
    var settings: () -> Void = {}
    var about: () -> Void = {}
    var quit: () -> Void = {}
    var resize: () -> Void = {}
}

struct PanelLayout: Equatable {
    static let width: CGFloat = 320

    static func heightLimit(visibleHeight: CGFloat?) -> CGFloat {
        min(610, max(180, (visibleHeight ?? 720) - 50))
    }

    let bodyHeight: CGFloat
    let footerHeight: CGFloat
    let size: NSSize
    var viewportHeight: CGFloat { size.height - footerHeight }
    var scrolls: Bool { bodyHeight > viewportHeight }

    init(volumes: Int, volumeFailure: Bool, activityFailure: Bool, maxHeight: CGFloat) {
        let storage: CGFloat = volumeFailure ? 72 : volumes == 0 ? 0 : 46 + 42 * CGFloat(volumes)
        bodyHeight = 240 + storage
        footerHeight = activityFailure ? 70 : 49
        size = NSSize(width: Self.width, height: min(maxHeight, bodyHeight + footerHeight))
    }
}

private extension NSTextField {
    // AppKit exposes the text cell separately when the field itself is ignored.
    func hideDuplicateTitle() {
        setAccessibilityElement(false)
        cell?.setAccessibilityElement(false)
    }

    func describeReading(_ label: String) {
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(label)
        setAccessibilityElement(true)
    }
}

private final class MetricsView: TopDownView {
    let plot = HistoryPlot()
    let meter = Meter()
    private let pressureDot = Meter()
    private let usage, memory, pressure, swap: NSTextField

    init() {
        let body = TopDownView(frame: NSRect(x: 0, y: 0, width: 286, height: 189))
        body.symbol("cpu", x: 0, centerY: 22)
        body.label("CPU", NSRect(x: 28, y: 12, width: 38, height: 20), weight: .medium)
            .hideDuplicateTitle()
        body.label("最近 60 秒", NSRect(x: 66, y: 12, width: 100, height: 20), size: 12, secondary: true)
            .hideDuplicateTitle()
        usage = body.label("—", NSRect(x: 205, y: 12, width: 83, height: 20),
                           size: 16, weight: .semibold, trailing: true)
        usage.describeReading("CPU 当前使用率，最近 60 秒趋势")
        plot.frame = NSRect(x: 0, y: 38, width: 286, height: 52)
        plot.setAccessibilityElement(false)
        body.addSubview(plot)
        body.divider(y: 102)
        body.symbol("memorychip", x: 0, centerY: 125)
        body.label("内存", NSRect(x: 28, y: 115, width: 55, height: 20), weight: .medium)
            .hideDuplicateTitle()
        memory = body.label("—", NSRect(x: 87, y: 115, width: 201, height: 20), weight: .medium, trailing: true)
        memory.toolTip = "估算已用内存 / 物理内存"
        memory.describeReading("估算已用内存与物理内存总量")
        meter.frame = NSRect(x: 0, y: 144, width: 286, height: 6)
        body.addSubview(meter)
        pressureDot.frame = NSRect(x: 0, y: 163, width: 9, height: 9)
        pressureDot.fraction = 1
        body.addSubview(pressureDot)
        pressure = body.label("—", NSRect(x: 14, y: 158, width: 115, height: 20), size: 12.5)
        swap = body.label("Swap —", NSRect(x: 130, y: 158, width: 158, height: 20),
                          size: 12.5, secondary: true, trailing: true)
        swap.toolTip = "已使用的交换空间"
        super.init(frame: NSRect(x: 17, y: 51, width: 286, height: 189))
        addSubview(body)
    }

    required init?(coder: NSCoder) { nil }

    func update(history: CPUHistory, reading: MemoryReading?) {
        let percent = history.current.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
        if usage.stringValue != percent { usage.stringValue = percent }
        plot.history = history
        let text = Display.memory(reading)
        if memory.stringValue != text { memory.stringValue = text }
        meter.fraction = reading.flatMap { value in
            value.used.map { Double($0) / Double(max(1, value.total)) }
        }
        let status = reading?.pressure ?? .unknown
        if pressure.stringValue != status.rawValue {
            pressure.stringValue = status.rawValue
            pressureDot.tint = switch status {
            case .normal: .systemGreen
            case .warning: .systemOrange
            case .critical: .systemRed
            case .unknown: .secondaryLabelColor
            }
            pressureDot.needsDisplay = true
        }
        let swapText = "Swap \(Display.swap(reading?.swap))"
        if swap.stringValue != swapText { swap.stringValue = swapText }
    }
}

private extension NSView {
    func divider(y: CGFloat) {
        let line = NSBox(frame: NSRect(x: 0, y: y, width: 286, height: 1))
        line.boxType = .separator
        addSubview(line)
    }
}

// The panel has no text inputs. Keep its actions in AppKit's key loop even
// when the system normally skips buttons during keyboard navigation.
private final class PanelButton: NSButton {
    override var canBecomeKeyView: Bool {
        isEnabled && !isHiddenOrHasHiddenAncestor && acceptsFirstResponder
    }
}

@MainActor
final class PanelController: NSViewController {
    private let store: MonitorStore
    private let actions: PanelActions
    private var maxHeight: CGFloat
    private let metrics = MetricsView()
    private let document = ColumnDocument(columnWidth: 286)
    private let storage = TopDownView()
    private let footer = TopDownView()
    private var scroll: NSScrollView?
    private var errorLabel: NSTextField?
    private var diskRows: [DiskRow]? = []
    private var diskControls: [(name: NSTextField, amount: NSTextField, bar: Meter)] = []
    private var layout: PanelLayout
    var panelFittingSize: NSSize { layout.size }
    private(set) var menuOpen = false

    init(store: MonitorStore, actions: PanelActions, maxHeight: CGFloat) {
        self.store = store
        self.actions = actions
        self.maxHeight = maxHeight
        layout = PanelLayout(volumes: store.visibleVolumes.count, volumeFailure: store.volumeFailure,
                             activityFailure: store.activityFailure, maxHeight: maxHeight)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = TopDownView(frame: NSRect(origin: .zero, size: layout.size))
        view = root
        let header = TopDownView(frame: NSRect(x: 17, y: 0, width: 286, height: 51))
        header.symbol("macmini", x: 0, centerY: 25, size: 21)
        let chip = header.label(store.preview ? "模拟数据" : store.device.chip,
                                NSRect(x: 138, y: 15, width: 150, height: 20),
                                size: 13, secondary: true, trailing: true)
        let width = min(150, chip.fittingSize.width)
        chip.frame.origin.x = 288 - width
        chip.frame.size.width = width
        header.label(store.device.name, NSRect(x: 39, y: 14, width: 241 - width, height: 22),
                     size: 17, weight: .semibold)
        header.divider(y: 50)
        document.addSubview(header)
        document.addSubview(metrics)
        document.addSubview(storage)
        root.addSubview(document)
        root.addSubview(footer)
        buildFooter()
        observeLayout()
        observeMetrics()
    }

    private func observeMetrics() {
        let (history, memory) = withObservationTracking {
            (store.history, store.memory)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeMetrics() }
        }
        metrics.update(history: history, reading: memory)
    }

    func updateHeightLimit(_ limit: CGFloat) {
        guard limit != maxHeight else { return }
        maxHeight = limit
        guard isViewLoaded else { return }
        updateLayout(volumes: store.visibleVolumes, failed: store.volumeFailure, activity: store.activityFailure)
    }

    private func observeLayout() {
        let (volumes, failed, activity) = withObservationTracking {
            (store.visibleVolumes, store.volumeFailure, store.activityFailure)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeLayout() }
        }
        updateLayout(volumes: volumes, failed: failed, activity: activity)
    }

    private func updateLayout(volumes: [Volume], failed: Bool, activity: Bool) {
        let old = layout
        layout = PanelLayout(volumes: volumes.count, volumeFailure: failed,
                             activityFailure: activity, maxHeight: maxHeight)
        let rows = failed ? nil : DiskRow.rows(for: volumes)
        if rows != diskRows {
            diskRows = rows
            rebuildStorage(rows)
        }
        updateCapacity(volumes)
        guard old != layout || footer.frame.isEmpty else { return }
        layoutBody()
        storage.frame = NSRect(x: document.inset, y: 240, width: document.columnWidth, height: layout.bodyHeight - 240)
        footer.frame = NSRect(x: 17, y: layout.viewportHeight, width: 303, height: layout.footerHeight)
        errorLabel?.isHidden = !activity
        for button in footer.subviews.compactMap({ $0 as? NSButton }) {
            button.frame.origin.y = layout.footerHeight - 39
        }
        if old.size != layout.size { actions.resize() }
    }

    // Keep the same content and footer when a volume change crosses the
    // height limit. A fitting panel needs neither a clip view nor a scroller.
    private func layoutBody() {
        let size = NSSize(width: PanelLayout.width, height: layout.bodyHeight)
        if layout.scrolls {
            document.frame.size.height = size.height
            if scroll == nil {
                document.removeFromSuperview()
                let wrapper = makeScrollView(document: document)
                view.addSubview(wrapper, positioned: .below, relativeTo: footer)
                scroll = wrapper
            }
            scroll?.frame = NSRect(x: 0, y: 0, width: size.width, height: layout.viewportHeight)
        } else {
            if let scroll {
                scroll.documentView = nil
                document.autoresizingMask = []
                view.replaceSubview(scroll, with: document)
                self.scroll = nil
            }
            document.frame = NSRect(origin: .zero, size: size)
        }
    }

    private func rebuildStorage(_ rows: [DiskRow]?) {
        storage.subviews = []
        diskControls.removeAll(keepingCapacity: true)
        guard rows?.isEmpty != true else { return }
        storage.divider(y: 0)
        storage.label("存储空间", NSRect(x: -2, y: 13, width: 200, height: 20), weight: .semibold)
        guard let rows else {
            storage.label("暂时无法读取磁盘", NSRect(x: -2, y: 41, width: 286, height: 20), secondary: true)
            return
        }
        for (index, volume) in rows.enumerated() {
            let y = CGFloat(index) * 42 + 41
            storage.symbol(volume.path == "/" ? "internaldrive" : "externaldrive", x: 0, centerY: y + 10)
            let amount = storage.label(" ", NSRect(x: 160, y: y, width: 128, height: 20),
                                       size: 13, trailing: true)
            let name = storage.label(volume.title, NSRect(x: 28, y: y, width: 124, height: 20))
            name.toolTip = "\(volume.name)  \(volume.path)"
            // Announce the full volume title and the current reading as one item.
            amount.describeReading(volume.title)
            name.hideDuplicateTitle()
            let bar = Meter(frame: NSRect(x: 30, y: y + 25, width: 256, height: 6))
            bar.tint = .secondaryLabelColor
            storage.addSubview(bar)
            diskControls.append((name, amount, bar))
        }
    }

    private func updateCapacity(_ volumes: [Volume]) {
        for (volume, row) in zip(volumes, diskControls) {
            row.bar.fraction = volume.fraction
            let text = Display.available(volume)
            guard row.amount.stringValue != text else { continue }
            row.amount.stringValue = text
            let width = min(128, row.amount.fittingSize.width)
            row.amount.frame.origin.x = 288 - width
            row.amount.frame.size.width = width
            row.name.frame.size.width = 252 - width
        }
    }

    private func buildFooter() {
        footer.divider(y: 0)
        errorLabel = footer.label("无法打开活动监视器，请重试", NSRect(x: 0, y: 4, width: 286, height: 18),
                                  size: 11, secondary: true)
        let activity = PanelButton(title: "打开活动监视器", target: self, action: #selector(openActivity))
        activity.isBordered = false
        activity.font = .systemFont(ofSize: 14)
        activity.alignment = .left
        activity.frame = NSRect(x: 0, y: 10, width: 150, height: 29)
        footer.addSubview(activity)
        func button(_ symbol: String, title: String, x: CGFloat, action: Selector) -> NSButton {
            let button = PanelButton(title: title, target: self, action: action)
            button.isBordered = false
            button.frame = NSRect(x: x, y: 10, width: 29, height: 29)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
                button.image = image.withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
                button.imagePosition = .imageOnly
            }
            footer.addSubview(button)
            return button
        }
        let settings = button("gearshape", title: "设置", x: 230, action: #selector(openSettings))
        let more = button("ellipsis.circle", title: "更多", x: 262, action: #selector(openMore(_:)))
        activity.nextKeyView = settings
        settings.nextKeyView = more
        more.nextKeyView = activity
    }

    @objc private func openActivity() { actions.activity() }
    @objc private func openSettings() { actions.settings() }
    @objc private func about() { actions.about() }
    @objc private func quit() { actions.quit() }
    @objc private func openMore(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "关于监视器", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出监视器", action: #selector(quit), keyEquivalent: "q").target = self
        menuOpen = true
        defer { menuOpen = false }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
}
