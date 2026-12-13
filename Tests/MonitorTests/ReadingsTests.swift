import Testing
import Darwin
@testable import Monitor

@Test func cpuIntervals() {
    var series = CPUHistory()
    func ticks(_ n: UInt64) -> Ticks { Ticks(user: n, system: n, idle: 6*n, nice: 0) }
    series.record(ticks(1), at: 0)
    #expect(series.current == nil)
    series.record(ticks(2), at: 1)
    #expect(series.current == 0.25)
    series.record(ticks(2), at: 2)
    #expect(series.current == nil)
    series.record(ticks(1), at: 3)
    #expect(series.current == nil)
    series.record(ticks(5), at: 8)
    #expect(series.points.first?.segment != series.points.last?.segment)
    for i in 9...120 { series.record(ticks(UInt64(i)), at: Double(i)) }
    #expect(series.points.count == 61)
    #expect(series.points.first?.time == 60)
    series.reset()
    #expect(series.points.isEmpty)
}

@Test func volumesAndFlags() {
    let local = UInt32(MNT_LOCAL)
    #expect(VolumeReader.accepts(path: "/", flags: local))
    #expect(VolumeReader.accepts(path: "/Volumes/Other", flags: local))
    #expect(!VolumeReader.accepts(path: "/System/Volumes/Data", flags: local))
    #expect(!VolumeReader.accepts(path: "/Volumes/Remote", flags: 0))
    #expect(!VolumeReader.accepts(path: "/Volumes/Test", flags: local | UInt32(MNT_DONTBROWSE)))
    #expect(Volume(id: "", path: "", name: "", capacity: 0, available: 0).fraction == nil)
    #expect(Volume(id: "", path: "", name: "", capacity: 100, available: 25).fraction == 0.75)
}

@Test func memoryEstimateUsesActualPageSizeAndCountsCacheOnce() {
    for size: UInt64 in [4096, 16384] {
        let value = MemoryReading.estimate(free: 20, speculative: 6, external: 40,
                                           purgeable: 5, pageSize: size, total: 100 * size)
        #expect(value == 41 * size)
        #expect(MemoryReading.estimate(free: 20, speculative: 0, external: 80, purgeable: 0,
                                       pageSize: size, total: 100 * size) == 0)
    }
}

@Test func invalidMemoryCountersNeverWrap() {
    func estimate(_ free: UInt32, _ spec: UInt32, _ external: UInt32, _ size: UInt64, _ total: UInt64) -> UInt64? {
        MemoryReading.estimate(free: free, speculative: spec, external: external, purgeable: 0,
                               pageSize: size, total: total)
    }
    #expect(estimate(1, 2, 4, 4096, 40960) == nil)
    #expect(estimate(0, 0, 0, 0, 40960) == nil)
    #expect(estimate(0, 0, 0, 4096, 0) == nil)
    #expect(estimate(.max, 0, .max, .max, .max) == nil)
}

@Test func unavailableAndZeroStayDistinct() {
    #expect(Display.memory(nil) == "—")
    let memory = MemoryReading(total: 8 << 30, used: 5 << 30, swap: nil, pressure: .unknown)
    #expect(Display.memory(memory) == "约 5.0 / 8 GB")
    #expect(Display.swap(nil) == "—")
    #expect(Display.swap(0) == "0 MB")
    #expect(Display.swap(4096) == "<1 MB")
    #expect(Display.swap(1 << 30) == "1.0 GB")
    for (raw, level): (Int32, Pressure) in [(0, .unknown), (1, .normal), (2, .warning), (4, .critical), (8, .unknown)] {
        #expect(SystemMetrics.pressure(level: raw) == level)
    }
}

@Test func diskFallbackUsesOneSourceAndChecksOverflow() {
    let normal = VolumeReader.sizes(capacity: 100, available: 25, blocks: 8, availableBlocks: 3, blockSize: 4096)
    #expect(normal.0 == 100 && normal.1 == 25)
    let partial = VolumeReader.sizes(capacity: 100, available: nil, blocks: 8, availableBlocks: 3, blockSize: 4096)
    #expect(partial.0 == 32768 && partial.1 == 12288)
    let overflow = VolumeReader.sizes(capacity: nil, available: nil, blocks: .max, availableBlocks: 1, blockSize: 4096)
    #expect(overflow.0 == 0 && overflow.1 == 0)
    func label(_ available: Int64) -> String {
        Display.available(Volume(id: "demo", path: "/", name: "Test", capacity: 1_000_000_000, available: available))
    }
    #expect(label(-1) == "—")
    #expect(label(1_000_000_001) == "—")
    #expect(label(0) == "0 MB 可用")
    #expect(label(4096) == "<1 MB 可用")
    #expect(label(1_000_000_000) == "1.0 GB 可用")
}

@Test func cpuGapAndWakeNeedANewBaseline() {
    var history = CPUHistory()
    func load(_ n: UInt64) -> Ticks { Ticks(user: n, system: 2*n, idle: 4*n, nice: n) }
    history.record(load(1), at: 1)
    history.record(load(2), at: 2)
    #expect(history.current == 0.5)
    history.record(nil, at: 3)
    history.record(load(4), at: 4)
    #expect(history.current == nil)
    history.record(load(5), at: 5)
    #expect(history.points.first?.segment != history.points.last?.segment)
    history.reset()
    history.record(load(10), at: 1000)
    #expect(history.points.isEmpty && history.current == nil)
    history.record(load(11), at: 1003)
    #expect(history.current == 0.5)
}

@Test func rapidVisibilityChangesKeepFullMinute() {
    var history = CPUHistory()
    // A succession of panel opens and closes can accept a sample every 0.5 s.
    for n in 0...160 {
        history.record(Ticks(user: UInt64(n), system: 0, idle: UInt64(n), nice: 0),
                       at: Double(n) / 2)
    }
    #expect(history.points.count == 121)
    #expect(history.points.first?.time == 20)
    #expect(history.points.last?.time == 80)
    #expect(history.current == 0.5)
}

@Test func expiredCPUBaselineCannotSupplyCurrentUsage() {
    var history = CPUHistory()
    func load(_ n: UInt64) -> Ticks { Ticks(user: n, system: 0, idle: n, nice: 0) }
    history.record(load(1), at: 1)
    history.record(load(2), at: 2)
    history.record(load(3), at: 2 + CPUHistory.duration)
    #expect(history.current == 0.5)
    #expect(history.points.first?.time == 2)

    // A stalled sampler can miss an entire window without a sleep notification.
    let resumed = 3 + 2 * CPUHistory.duration
    history.record(load(100), at: resumed)
    #expect(history.current == nil)
    #expect(history.points.isEmpty)
    history.record(load(101), at: resumed + 3)
    #expect(history.current == 0.5)
    #expect(history.points.map(\.time) == [resumed + 3])
}

@Test func invalidVolumeSizesFallBackTogether() {
    for (capacity, available) in [(0, 0), (-1, 0), (100, -1), (100, 101)] {
        let pair = VolumeReader.sizes(capacity: capacity, available: available,
                                      blocks: 8, availableBlocks: 3, blockSize: 4096)
        #expect(pair.0 == 32_768 && pair.1 == 12_288)
    }
    let full = VolumeReader.sizes(capacity: 100, available: 0, blocks: 8, availableBlocks: 3, blockSize: 4096)
    #expect(full.0 == 100 && full.1 == 0)
    let invalid = VolumeReader.sizes(capacity: 100, available: 101, blocks: 8, availableBlocks: 9, blockSize: 4096)
    #expect(invalid.0 == 0 && invalid.1 == 0)
}
