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

@Test func memoryEstimate() {
    func result(_ external: Int64) -> UInt64? {
        MemoryReading.estimate(active: 100, inactive: 50, wired: 20, compressed: 5,
                               external: external, purgeable: 5, pageSize: 16_384, total: 120 * 16_384)
    }
    #expect(result(70) == 100 * 16_384)
    #expect(result(180) == nil)
    #expect(result(1) == nil)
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
