// Isolated, finite diagnostic. No preferences, login service or process list.
import Foundation
import Darwin
#if DESKTOP_PROBE
import AppKit
#endif

@main
enum Accuracy {
    // Independent path: sum the per-CPU Mach counters across logical processors.
    static func perCore() -> (busy: UInt64, total: UInt64)? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var count: natural_t = 0
        var values: processor_info_array_t?
        var length: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &values, &length) == KERN_SUCCESS,
              let values else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: values)),
                          vm_size_t(Int(length) * MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        guard count > 0, Int(length) == Int(count) * stride else { return nil }
        var idle: UInt64 = 0, total: UInt64 = 0
        for index in 0..<Int(length) {
            let ticks = UInt64(UInt32(bitPattern: values[index]))
            total += ticks
            if index % stride == Int(CPU_STATE_IDLE) { idle += ticks }
        }
        return (total - idle, total)
    }

    static func disks() -> [String] {
        guard let disks = VolumeReader.read() else { return ["# disks unavailable"] }
        return disks.enumerated().map { index, disk in
            var fs = statfs()
            guard disk.fraction != nil, statfs(disk.path, &fs) == 0 else { return "# disk \(index) unavailable" }
            let unit = UInt64(fs.f_bsize)
            return "# disk \(index) capacity=\(disk.capacity) stat_capacity=\(fs.f_blocks * unit) available=\(disk.available) stat_available=\(fs.f_bavail * unit)"
        }
    }

    static func number(_ x: Double?) -> String {
        guard let x, x.isFinite else { return "NA" }
        return String(format: "%.3f", x)
    }

    @MainActor static func main() async throws {
        #if DESKTOP_PROBE
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let file = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("accuracy-\(UUID().uuidString).csv")
        #endif
        var lines = disks()
        lines.append("start_epoch,end_epoch,cpu_pct,per_core_pct,memory_used_GiB,legacy_GiB,total_GiB,swap_bytes,pressure")
        for _ in 0..<12 {
            let begin = Date().timeIntervalSince1970
            let a = SystemMetrics.cpu()
            let b = perCore()
            try await Task.sleep(for: .seconds(5))
            let c = SystemMetrics.cpu()
            let d = perCore()
            let snapshot = SystemMetrics.vmSnapshot()
            let memory = SystemMetrics.memory(snapshot: snapshot)
            let legacy = snapshot.flatMap { vm -> Double? in
                let pages = Int64(vm.active_count) + Int64(vm.inactive_count) + Int64(vm.wire_count)
                    + Int64(vm.compressor_page_count) - Int64(vm.external_page_count) - Int64(vm.purgeable_count)
                let bytes = Double(pages) * Double(getpagesize())
                return (0...Double(memory.total)).contains(bytes) ? bytes / 1_073_741_824 : nil
            }
            let end = Date().timeIntervalSince1970
            var reference: Double?
            if let b, let d, d.total > b.total, d.busy >= b.busy {
                reference = 100 * Double(d.busy - b.busy) / Double(d.total - b.total)
            }
            let cpu = a.flatMap { c?.usage(since: $0) }.map { 100 * $0 }
            let gib = 1_073_741_824.0
            let row = [number(begin), number(end), number(cpu), number(reference),
                       number(memory.used.map { Double($0) / gib }), number(legacy), number(Double(memory.total) / gib),
                       memory.swap.map(String.init) ?? "NA", memory.pressure.rawValue]
            lines.append(row.joined(separator: ","))
        }
        lines.append("# complete")
        let report = lines.joined(separator: "\n") + "\n"
        #if DESKTOP_PROBE
        try report.write(to: file, atomically: true, encoding: .utf8)
        #else
        print(report, terminator: "")
        #endif
    }
}
