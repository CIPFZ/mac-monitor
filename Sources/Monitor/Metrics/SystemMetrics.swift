import Foundation
import Darwin
import IOKit

enum SystemMetrics {
    private static let host = mach_host_self()

    static func cpu() -> Ticks? {
        var value = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: value) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &value) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = value.cpu_ticks
        return Ticks(user: UInt64(t.0), system: UInt64(t.1), idle: UInt64(t.2), nice: UInt64(t.3))
    }

    static func pressure() -> Pressure {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .unknown
        }
        return pressure(level: level)
    }

    static func pressure(level: Int32) -> Pressure {
        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return .unknown
        }
    }

    static func vmSnapshot() -> vm_statistics64_data_t? {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return vm
    }

    static func memory(snapshot: vm_statistics64_data_t? = vmSnapshot()) -> MemoryReading {
        let total = ProcessInfo.processInfo.physicalMemory
        let used = snapshot.flatMap { vm in
            MemoryReading.estimate(free: vm.free_count, speculative: vm.speculative_count,
                                   external: vm.external_page_count, purgeable: vm.purgeable_count,
                                   pageSize: UInt64(getpagesize()), total: total)
        }
        var swap = xsw_usage()
        var size = MemoryLayout.size(ofValue: swap)
        let readSwap = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        return MemoryReading(total: total, used: used, swap: readSwap ? swap.xsu_used : nil, pressure: pressure())
    }

    static func device() -> Device {
        var bytes = [UInt8](repeating: 0, count: 256)
        var size = bytes.count
        let ok = sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0
        let chip = ok ? String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) : ""
        let node = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        var name = "Mac"
        if node != 0 {
            defer { IOObjectRelease(node) }
            if let data = IORegistryEntryCreateCFProperty(node, "product-name" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
                let full = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                if !full.isEmpty { name = full.components(separatedBy: " (")[0] }
            }
        }
        return Device(name: name, chip: chip)
    }
}

enum VolumeReader {
    static func accepts(path: String, flags: UInt32) -> Bool {
        guard path == "/" || (path as NSString).deletingLastPathComponent == "/Volumes" else { return false }
        return flags & UInt32(MNT_LOCAL) != 0 && flags & UInt32(MNT_DONTBROWSE | MNT_AUTOMOUNTED) == 0
    }

    // Use a pair from one source. Mixing a fresh URL value with cached
    // mount statistics can produce an impossible fraction after a resize.
    static func sizes(capacity: Int?, available: Int?, blocks: UInt64,
                      availableBlocks: UInt64, blockSize: UInt32) -> (Int64, Int64) {
        if let capacity, let available, capacity > 0, (0...capacity).contains(available) {
            return (Int64(capacity), Int64(available))
        }
        let unit = UInt64(blockSize)
        guard unit > 0, blocks <= UInt64(Int64.max) / unit,
              availableBlocks <= blocks else { return (0, 0) }
        return (Int64(blocks * unit), Int64(availableBlocks * unit))
    }

    static func read() -> [Volume]? {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        guard let mounts else { return nil }
        defer { free(mounts) }
        guard count > 0 else { return nil }
        var rows: [Volume] = []
        var seen = Set<String>()
        for var fs in UnsafeBufferPointer(start: mounts, count: Int(count)) {
            let path = withUnsafeBytes(of: &fs.f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard accepts(path: path, flags: fs.f_flags) else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeUUIDStringKey,
                                              .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
            let values = try? url.resourceValues(forKeys: keys)
            let id = values?.volumeUUIDString.map { "uuid:" + $0 } ?? "mount:\(fs.f_fsid.val.0):\(path)"
            guard seen.insert(id).inserted else { continue }
            let fallback = path == "/" ? "启动磁盘" : url.lastPathComponent
            let (capacity, available) = sizes(capacity: values?.volumeTotalCapacity,
                                              available: values?.volumeAvailableCapacity,
                                              blocks: fs.f_blocks, availableBlocks: fs.f_bavail,
                                              blockSize: fs.f_bsize)
            rows.append(Volume(id: id, path: path, name: values?.volumeName ?? fallback,
                               capacity: capacity, available: available))
        }
        return rows.sorted { a, b in
            if a.path == "/" || b.path == "/" { return a.path == "/" && b.path != "/" }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.path < b.path : order == .orderedAscending
        }
    }
}
