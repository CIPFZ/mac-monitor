import Foundation

// Only analyse a complete run. Counters in this file describe Monitor itself.
func check(_ valid: Bool, _ message: String) {
    if !valid {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

struct Sample {
    let phase: String
    let t, cpu, mb, rss: Double
    let interrupts, idle, threads: UInt64
    let lifetimeMB: Double?
    let heapMB, graphicsMB: Double?

    init(_ row: Substring) {
        let f = row.split(separator: ",", omittingEmptySubsequences: false)
        check(f.count == columnCount, "Invalid row: \(row)")
        if f.count == 22 {
            let extra = f.dropFirst(12).compactMap { UInt64($0) }
            check(extra.count == 10 && extra[0] > 0 && extra[8] > 0, "Invalid VM counters")
            lifetimeMB = Double(extra[0]) / 1e6
            graphicsMB = Double(extra[3]) / 1e6
            heapMB = Double(extra[5]) / 1e6
        } else {
            lifetimeMB = nil
            graphicsMB = nil
            heapMB = nil
        }
        phase = String(f[0])
        t = Double(f[2]) ?? .nan
        cpu = Double(f[3]) ?? .nan
        mb = (Double(f[4]) ?? .nan) / 1e6
        rss = (Double(f[5]) ?? .nan) / 1e6
        guard let i = UInt64(f[6]), let p = UInt64(f[7]), let n = UInt64(f[8]) else {
            check(false, "Invalid counters")
            exit(1)
        }
        interrupts = i
        idle = p
        threads = n
        check(t.isFinite && cpu.isFinite && cpu >= 0 && mb.isFinite && mb > 0 &&
              rss.isFinite && rss > 0 && threads > 0, "Invalid sample")
        let open = phase == "open"
        check(f[9] == (open ? "1" : "0") && f[10] == (open ? "1" : "0"), "Unexpected panel visibility at \(t)")
        check(f[11] == (open ? "1" : (phase == "return" || phase == "released") ? "2" : "0"), "Unexpected panel transition")
    }
}

func summarize(_ rows: [Sample], _ minimum: Double) {
    check(rows.count >= 2, "Missing phase")
    let first = rows[0], last = rows[rows.count - 1]
    let elapsed = last.t - first.t
    check(elapsed >= minimum, "Short \(first.phase) phase")
    var peak = 0.0, mb = 0.0, rss = 0.0, maxGap = 0.0
    for (a, b) in zip(rows, rows.dropFirst()) {
        let dt = b.t - a.t
        check(dt > 0 && b.cpu >= a.cpu && b.interrupts >= a.interrupts && b.idle >= a.idle,
              "Clock or counter reset")
        maxGap = max(maxGap, dt)
        peak = max(peak, 100 * (b.cpu - a.cpu) / dt)
        mb += dt * (a.mb + b.mb) / 2
        rss += dt * (a.rss + b.rss) / 2
    }
    let cpu = last.cpu - first.cpu
    let wakes = last.interrupts - first.interrupts
    let interval = elapsed / Double(rows.count - 1)
    let values = [elapsed, interval, maxGap, cpu, 100 * cpu / elapsed, peak,
                  mb / elapsed, rows.map(\.mb).max()!, first.mb, last.mb,
                  rss / elapsed, rows.map(\.rss).max()!, Double(wakes) / elapsed]
    let numbers = values.map { String(format: "%.6f", $0) }.joined(separator: ",")
    let threads = rows.map(\.threads)
    // Nearest-rank percentiles of samples, not time-weighted averages.
    let sorted = rows.map(\.mb).sorted()
    let p95 = sorted[(sorted.count * 95 - 1) / 100]
    let maxWakeDelta = zip(rows, rows.dropFirst()).map { $1.interrupts - $0.interrupts }.max()!
    let extra = [String(format: "%.6f", p95), String(maxWakeDelta),
                 first.lifetimeMB.map { String(format: "%.6f", $0) } ?? "",
                 last.lifetimeMB.map { String(format: "%.6f", $0) } ?? ""].joined(separator: ",")
    print("\(first.phase),\(rows.count),\(numbers),\(wakes),\(last.idle - first.idle),\(threads.min()!),\(threads.max()!),\(extra)")
}

// Assign a boundary to the first actual sample at or after each minute.
// Adjacent windows share that endpoint. No partial CPU or wake counts.
func minutes(_ phase: [Sample]) {
    var start = 0
    for minute in 1...10 {
        let target = phase[0].t + Double(minute * 60)
        guard let end = phase.indices.first(where: { phase[$0].t >= target }), end > start else {
            check(false, "Missing minute boundary")
            return
        }
        let first = phase[start], last = phase[end]
        let elapsed = last.t - first.t
        let window = phase[start...end]
        func mean(_ value: (Sample) -> Double) -> Double {
            var area = 0.0
            for (a,b) in zip(window, window.dropFirst()) {
                area += (b.t - a.t) * (value(a) + value(b)) / 2
            }
            return area / elapsed
        }
        let values = [elapsed, mean { $0.mb }, mean { $0.heapMB! }, mean { $0.graphicsMB! },
                      100 * (last.cpu - first.cpu) / elapsed,
                      Double(last.interrupts - first.interrupts) / elapsed,
                      Double(last.idle - first.idle) / elapsed]
        print("\(first.phase),\(minute)," + values.map { String(format: "%.6f", $0) }.joined(separator: ","))
        start = end
    }
}

let legacy = CommandLine.arguments.last == "--legacy-0.6.3"
let byMinute = CommandLine.arguments.last == "--minutes"
check(CommandLine.arguments.count == (legacy || byMinute ? 3 : 2),
      "Usage: Summarize run.csv [--legacy-0.6.3|--minutes]")
let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let lines = text.split(whereSeparator: \.isNewline)
let profile = lines.last == "# profile"
check(profile || lines.last == "# complete", "Incomplete or interrupted run")
let columnCount = lines.first?.split(separator: ",").count ?? 0
check(columnCount == 12 || columnCount == 22, "Unsupported counter format")
if columnCount == 22 {
    let header = lines[0].split(separator: ",", omittingEmptySubsequences: false)
    check(header[12] == "lifetime_peak_bytes" && header[15] == "graphics_bytes" &&
          header[17] == "heap_bytes", "Missing VM counters")
}
let samples = lines.dropFirst().dropLast().map(Sample.init)
for (prev, next) in zip(samples, samples.dropFirst()) {
    check(next.t > prev.t && next.cpu >= prev.cpu && next.interrupts >= prev.interrupts &&
          next.idle >= prev.idle && (next.lifetimeMB ?? 0) >= (prev.lifetimeMB ?? 0), "Counter reset")
}
let diagnostic = samples.last?.phase == "released"
let phases = ["warmup", "closed", "open", "return"] + (diagnostic ? ["released"] : [])
let order = samples.reduce(into: [String]()) { result, item in
    if result.last != item.phase { result.append(item.phase) }
}
check(order == phases, "Unexpected phase sequence")
if profile { FileHandle.standardError.write(Data("Short profile only, not a full baseline.\n".utf8)) }
if byMinute {
    check(columnCount == 22 && !profile && !diagnostic, "Minutes require a complete VM baseline")
    for (a,b) in zip(samples, samples.dropFirst()) {
        let gap = b.t - a.t
        if a.phase != b.phase {
            check(gap <= 10, "Long phase transition")
        } else {
            let interval = a.phase == "open" ? 1.0 : 3.0
            check(gap >= interval * 0.9 && gap < interval * 2, "Unexpected sample cadence")
        }
    }
    let sections = phases.map { name in samples.filter { $0.phase == name } }
    for section in sections {
        let required = section[0].phase == "warmup" ? 60.0 : 600.0
        check(section.last!.t - section[0].t >= required, "Short measurement phase")
    }
    print("phase,minute,seconds,mean_footprint_MB,mean_heap_MB,mean_graphics_MB,cpu_pct,interrupts_per_s,package_idle_per_s")
    for section in sections.dropFirst() { minutes(section) }
    exit(0)
}
print("phase,samples,seconds,mean_gap_s,max_gap_s,cpu_s,cpu_pct,peak_interval_cpu_pct,mean_footprint_MB,peak_footprint_MB,first_footprint_MB,last_footprint_MB,mean_RSS_MB,peak_RSS_MB,interrupts_per_s,interrupts,package_idle_wakeups,min_threads,max_threads,p95_footprint_MB,max_interval_interrupts,lifetime_peak_at_start_MB,lifetime_peak_at_end_MB")
for phase in phases {
    let minimum: Double = diagnostic
        ? (["return", "released"].contains(phase) ? 60 : 15)
        : (phase == "warmup" || (legacy && phase == "return") ? 60 : 600)
    let profileMinimum: Double = phase == "open" ? 120 : phase == "return" ? 60 : 9
    summarize(samples.filter { $0.phase == phase }, profile ? profileMinimum : minimum)
}
