// Appended only to the temporary benchmark target, never shipped in Monitor.
import Darwin

private struct ProcessSample {
    let time: Double
    let cpu: Double
    let footprint: UInt64
    let resident: UInt64
    let interrupts: UInt64
    let packageIdle: UInt64
    let threads: Int32
    #if DETAILED_VM
    let vm: task_vm_info_data_t
    let heap: UInt64
    #endif

    init() throws {
        time = ProcessInfo.processInfo.systemUptime
        var usage = rusage()
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        var task = proc_taskinfo()
        let size = Int32(MemoryLayout.size(ofValue: task))
        guard result == 0, getrusage(RUSAGE_SELF, &usage) == 0,
              proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &task, size) == size
        else { throw ProbeError.counters }
        cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        footprint = info.ri_phys_footprint
        resident = info.ri_resident_size
        interrupts = info.ri_interrupt_wkups
        packageIdle = info.ri_pkg_idle_wkups
        threads = task.pti_threadnum
        #if DETAILED_VM
        var usageVM = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: usageVM) / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &usageVM) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS, usageVM.ledger_phys_footprint_peak > 0 else {
            throw ProbeError.counters
        }
        vm = usageVM
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        heap = UInt64(stats.size_in_use)
        #endif
    }
}

private enum ProbeError: Error { case counters, interaction, sleep, interval, missingPanel }

