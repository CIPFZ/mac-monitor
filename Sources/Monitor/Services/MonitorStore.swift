import Foundation
import Observation

private actor Reader {
    func capture() -> (Ticks?, MemoryReading) {
        (SystemMetrics.cpu(), SystemMetrics.memory())
    }
}

@MainActor @Observable
final class MonitorStore {
    let preview: Bool
    let device: Device
    let preferences: Preferences
    let login: LoginModel
    private(set) var history = CPUHistory()
    private(set) var memory: MemoryReading?
    private var lastVolumes: [Volume] = []
    private var awaitingWakeSnapshot = false
    var volumes: [Volume] { awaitingWakeSnapshot ? [] : lastVolumes }
    private(set) var volumeFailure = false
    var activityFailure = false
    var visibleVolumes: [Volume] { volumes.filter { preferences.shows($0) } }

    @ObservationIgnored private var visible = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var pressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var pressureEvent = Pressure.unknown
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var diskLoop: Task<Void, Never>?
    @ObservationIgnored private var diskRefresh: Task<Void, Never>?
    @ObservationIgnored private var diskRevision = 0
    private let reader = Reader()
    private let volumeQueue = DispatchQueue(label: "Monitor.Volumes", qos: .utility)

    init(preview: Bool = false, loginService: (any LoginService)? = nil) {
        self.preview = preview
        preferences = Preferences(defaults: preview ? nil : .standard)
        device = preview ? Device(name: "Mac mini", chip: "Apple M6") : SystemMetrics.device()
        login = LoginModel(loginService ?? (preview ? MockLoginService() : MacLoginService()))
        preferences.intervalChanged = { [weak self] in
            if self?.visible == true { self?.schedule() }
        }
        if preview { loadFixtures() }
    }

    private func loadFixtures() {
        var work: UInt64 = 0
        for second in 0...61 {
            let fraction: UInt64 = switch second {
            case 22: 51
            case 48: 76
            case 21, 23, 47, 49: 25
            case 61: 12
            default: UInt64(7 + (second * 7) % 11)
            }
            work += fraction
            history.record(Ticks(user: work, system: 0, idle: UInt64(second + 1)*100 - work, nice: 0),
                           at: Double(second))
        }
        memory = MemoryReading(total: 16 << 30, used: 11_596_411_699, swap: 256 << 20, pressure: .normal)
        lastVolumes = [
            Volume(id: "demo:1", path: "/", name: "Macintosh HD", capacity: 245_000_000_000, available: 146_000_000_000),
            Volume(id: "demo:2", path: "/Volumes/workspace", name: "workspace", capacity: 512_000_000_000, available: 496_000_000_000)
        ]
    }

    func start() {
        guard !running, !preview else { return }
        running = true
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressureSource = source
        source.setEventHandler { [weak self] in
            guard let self, let data = self.pressureSource?.data else { return }
            let level: Pressure = data.contains(.critical) ? .critical : (data.contains(.warning) ? .warning : .normal)
            self.pressureEvent = level
            self.memory?.pressure = level
        }
        source.resume()
        schedule()
        diskLoop = Task { [weak self] in
            while !Task.isCancelled {
                // A periodic tick must not invalidate a slow but current read.
                // Explicit volume changes still supersede the pending result.
                if self?.diskRefresh == nil { self?.refreshVolumes() }
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(2))
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        sampling?.cancel()
        diskLoop?.cancel()
        diskRefresh?.cancel()
        diskRevision += 1
        pressureSource?.cancel()
        pressureSource = nil
        pressureEvent = .unknown
        history.reset()
        memory = nil
        // Keep mount identities for session choices, but never show stale
        // capacities while the first post-wake read is pending.
        awaitingWakeSnapshot = true
        volumeFailure = false
    }

    func setVisible(_ value: Bool) {
        guard visible != value else { return }
        visible = value
        schedule()
    }

    private func schedule() {
        guard running else { return }
        sampling?.cancel()
        let delay = visible ? preferences.interval : 3
        sampling = Task { [weak self, reader] in
            while !Task.isCancelled {
                let (ticks, sample) = await reader.capture()
                guard !Task.isCancelled else { break }
                self?.accept(ticks, sample)
                try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100))
            }
        }
    }

    private func accept(_ ticks: Ticks?, _ sample: MemoryReading) {
        let time = ProcessInfo.processInfo.systemUptime
        if time - history.time >= CPUHistory.minimumInterval || history.time == 0 {
            history.record(ticks, at: time)
        }
        var result = sample
        if result.pressure == .unknown { result.pressure = pressureEvent }
        memory = result
    }

    func refreshVolumes(unmountedPath: String? = nil) {
        guard !preview else { return }
        if let path = unmountedPath, let index = lastVolumes.firstIndex(where: { $0.path == path }) {
            // A slow volume can hold up the serial reader. An unmount is
            // authoritative even if the next enumeration fails.
            lastVolumes.remove(at: index)
            preferences.discardUnmounted(lastVolumes)
        }
        guard running else { return }
        diskRevision += 1
        guard diskRefresh == nil else { return }
        diskRefresh = Task { [weak self, volumeQueue] in
            defer {
                self?.diskRefresh = nil
                if Task.isCancelled && self?.running == true { self?.refreshVolumes() }
            }
            while let self, !Task.isCancelled {
                let revision = self.diskRevision
                let result: [Volume]? = await withCheckedContinuation { continuation in
                    volumeQueue.async { continuation.resume(returning: VolumeReader.read()) }
                }
                guard !Task.isCancelled else { return }
                guard revision == self.diskRevision else { continue }
                self.acceptVolumes(result)
                return
            }
        }
    }

    func acceptVolumes(_ result: [Volume]?) {
        let failed = result == nil
        if volumeFailure != failed { volumeFailure = failed }
        guard let result else { return }
        if awaitingWakeSnapshot { awaitingWakeSnapshot = false }
        guard result != lastVolumes else { return }
        preferences.discardUnmounted(result)
        lastVolumes = result
    }
}
