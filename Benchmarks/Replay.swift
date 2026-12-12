// Headless exercise of the store and hosting controller, without a real popover.
import AppKit
import Darwin

@main @MainActor
enum Replay {
    static var samplers = 0
    static var diskTimers = 0
    static var reads = 0

    static func record(_ cycle: Int, expected: Int) {
        var info = rusage_info_v0()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        precondition(rc == 0)
        print("\(cycle),\(samplers),\(diskTimers),\(reads),\(info.ri_phys_footprint)")
        fflush(nil)
        precondition(samplers == expected && diskTimers == expected && reads == 0,
                     "Unexpected live sampling tasks after settling")
    }

    static func main() async throws {
        let store = MonitorStore(loginService: MockLoginService())
        weak var prior: PanelController?
        store.start()
        try await Task.sleep(for: .seconds(2))
        print("cycle,sampling_loops,disk_timers,active_reads,footprint_bytes")
        record(0, expected: 1)
        for i in 1...50 {
            var current: PanelController? = autoreleasepool {
                let host = PanelController(store: store, actions: PanelActions(), maxHeight: 610)
                _ = host.view
                precondition(host.panelFittingSize.height > 0)
                store.setVisible(true)
                return host
            }
            prior = current
            let previous = store.history.points.map(\.time)
            try await Task.sleep(for: .milliseconds(500))
            store.setVisible(false)
            current = nil
            try await Task.sleep(for: .milliseconds(500))
            guard prior == nil else { print("Host retained at cycle \(i)"); exit(1) }
            let expected = previous.filter { store.history.time - $0 <= CPUHistory.duration }
            guard store.history.points.map(\.time).starts(with: expected) else {
                print("History lost at cycle \(i)")
                exit(1)
            }
            record(i, expected: 1)
        }
        store.stop()
        try await Task.sleep(for: .seconds(1))
        record(51, expected: 0)
    }
}
