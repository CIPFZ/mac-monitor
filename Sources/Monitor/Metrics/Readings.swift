import Foundation

struct Ticks: Sendable {
    let user, system, idle, nice: UInt64

    func usage(since old: Self) -> Double? {
        guard user >= old.user, system >= old.system, idle >= old.idle, nice >= old.nice else { return nil }
        let busy = (user - old.user) + (system - old.system) + (nice - old.nice)
        let all = busy + (idle - old.idle)
        return all > 0 ? Double(busy) / Double(all) : nil
    }
}

struct CPUHistory: Sendable {
    struct Point: Sendable {
        let time: Double
        let fraction: Double
        let segment: Int
    }

    static let duration = 60.0
    static let minimumInterval = 0.45
    // Include both endpoints even at the fastest accepted sampling rate.
    static let maximumPoints = Int(duration / minimumInterval) + 1
    private(set) var points: [Point] = []
    private(set) var current: Double?
    private(set) var time = 0.0
    private var previous: Ticks?
    private var segment = 0

    mutating func reset() { self = Self() }

    mutating func record(_ ticks: Ticks?, at now: Double) {
        // A counter older than the whole chart cannot describe current usage.
        if now < time || now - time > Self.duration { reset() }
        time = now
        points.removeAll { now - $0.time > Self.duration }
        current = previous.flatMap { ticks?.usage(since: $0) }
        previous = ticks
        guard let current else {
            segment += 1
            return
        }
        let point = Point(time: now, fraction: current, segment: segment)
        // Avoid crowding the 60 s window with repeated open/close refreshes.
        if let last = points.last, last.segment == segment, now - last.time < Self.minimumInterval {
            points.removeLast()
        }
        points.append(point)
        if points.count > Self.maximumPoints { points.removeFirst(points.count - Self.maximumPoints) }
    }
}

enum Pressure: String, Sendable {
    case normal = "压力正常", warning = "压力紧张", critical = "内存不足", unknown = "压力待确认"
}

struct MemoryReading: Sendable {
    let total: UInt64
    let used: UInt64?
    let swap: UInt64?
    var pressure: Pressure

    // Speculative file pages are already part of free_count. Count them
    // with the file cache only once. Keep the result an estimate.
    static func estimate(free: UInt32, speculative: UInt32, external: UInt32, purgeable: UInt32,
                         pageSize: UInt64, total: UInt64) -> UInt64? {
        guard total > 0, pageSize > 0, speculative <= free else { return nil }
        let unused = UInt64(free - speculative) + UInt64(external) + UInt64(purgeable)
        guard unused <= total / pageSize else { return nil }
        return total - unused * pageSize
    }
}

struct Volume: Identifiable, Equatable, Sendable {
    let id: String
    let path: String
    let name: String
    let capacity: Int64
    let available: Int64
    var persistent: Bool { id.hasPrefix("uuid:") }
    var fraction: Double? {
        guard capacity > 0, (0...capacity).contains(available) else { return nil }
        return 1 - Double(available) / Double(capacity)
    }
}

struct Device: Sendable {
    let name: String
    let chip: String
}
