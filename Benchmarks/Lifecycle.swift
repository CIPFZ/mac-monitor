import AppKit

// Only linked into the isolated desktop probe. Record accepted snapshots,
// not just notifications, and keep volume names, paths and UUIDs off disk.
@MainActor
enum Lifecycle {
    static var samplers = 0
    static var timers = 0
    static var reads = 0
    private static var ids: [String: Int] = [:]
    private static var names: [String: Int] = [:]
    private static let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    private static let stop = directory.appendingPathComponent("finish")
    private static var output: FileHandle?

    static func begin(_ store: MonitorStore) {
        do {
            let url = directory.appendingPathComponent("lifecycle-\(UUID().uuidString).csv")
            let header = "unix_s,uptime_s,event,samplers,timers,reads,points,cpu,memory,volume_error,volumes\n"
            try Data(header.utf8).write(to: url, options: .withoutOverwriting)
            output = try FileHandle(forWritingTo: url)
            try output?.seekToEnd()
            record("start", store)
            Task {
                for _ in 0..<300 {
                    try? await Task.sleep(for: .seconds(2), clock: .suspending)
                    if FileManager.default.fileExists(atPath: stop.path) {
                        await finish(store, requested: true)
                        return
                    }
                }
                await finish(store, requested: false)
            }
        } catch { NSApp.terminate(nil) }
    }

    private static func number(_ value: String, in table: inout [String: Int]) -> Int {
        if let number = table[value] { return number }
        let next = table.count + 1
        table[value] = next
        return next
    }

    static func record(_ event: String, _ store: MonitorStore) {
        guard let output else { return }
        let wall = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        let cpu = store.history.current.map { String($0) } ?? "-"
        let volumes = store.volumes.map { volume in
            let identity = number(volume.id, in: &ids)
            let name = number(volume.name, in: &names)
            let kind = volume.persistent ? "u" : "m"
            let valid = volume.fraction == nil ? "?" : "+"
            return "\(kind)\(identity):\(name)\(valid)"
        }.joined(separator: "|")
        let row = "\(wall),\(uptime),\(event),\(samplers),\(timers),\(reads)," +
            "\(store.history.points.count),\(cpu),\(store.memory != nil),\(store.volumeFailure),\(volumes)\n"
        do { try output.write(contentsOf: Data(row.utf8)) }
        catch { NSApp.terminate(nil) }
    }

    static func stopAndWait(_ store: MonitorStore) async -> Bool {
        store.stop()
        for _ in 0..<50 {
            if samplers == 0 && timers == 0 && reads == 0 { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return samplers == 0 && timers == 0 && reads == 0
    }

    private static func finish(_ store: MonitorStore, requested: Bool) async {
        let settled = await stopAndWait(store)
        record("stop", store)
        let end = requested && settled ? "complete" : "timeout"
        try? output?.write(contentsOf: Data("# \(end)\n".utf8))
        try? output?.close()
        output = nil
        NSApp.terminate(nil)
    }
}
