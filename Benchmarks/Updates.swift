// Deterministic observation and layout checks without a real window.
import AppKit
import Darwin

@main @MainActor
enum Updates {
    static var layouts = 0
    static var metrics = 0

    static func cpuTime() -> Double {
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    static func main() async {
        let store = MonitorStore(preview: true)
        let host = PanelController(store: store, actions: PanelActions(), maxHeight: 610)
        let size = host.panelFittingSize
        host.view.setFrameSize(size)
        var busy: UInt64 = 0
        func update(_ i: Int) async {
            let prior = metrics
            busy += UInt64(7 + i % 17)
            store.simulate(i, busy: busy)
            for _ in 0..<100 where prior == metrics { await Task.yield() }
            precondition(metrics == prior + 1, "Expected a single coalesced metric update")
            host.view.layoutSubtreeIfNeeded()
            precondition(host.panelFittingSize == size)
        }
        for i in 1...90 { await update(i) }
        print("batch,updates,layout_observations,metric_observations,cpu_us_per_update")
        for batch in 0..<5 {
            layouts = 0
            metrics = 0
            let start = cpuTime()
            for i in 1...200 { await update(90 + batch * 200 + i) }
            let elapsed = cpuTime() - start
            print("\(batch),200,\(layouts),\(metrics),\(elapsed * 1e6 / 200)")
            precondition(metrics == 200 && layouts == 0)
        }
    }
}
