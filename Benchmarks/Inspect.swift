import Foundation

// Diagnostic CSVs contain ASCII identifiers and numeric counters, no quoted fields.
func check(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

typealias Row = [Substring]

func number(_ row: Row, _ index: Int) -> Double {
    guard let value = Double(row[index]), value.isFinite, value >= 0 else {
        check(false, "Invalid counter")
        exit(1)
    }
    return value
}

func format(_ value: Double) -> String { String(format: "%.6f", value) }
func mb(_ row: Row, _ index: Int) -> String { format(number(row, index) / 1e6) }

func presentation(_ rows: [Row]) {
    print("cycle,content,animation,before_MB,open_peak_MB,peak_at_ms,heap_at_peak_MB,graphics_at_peak_MB,purgeable_at_peak_MB,shown_MB,closing_peak_MB,closed_MB,lifetime_peak_MB")
    let expected = [("empty", "true"), ("panel", "true"), ("panel", "false"), ("empty", "false")]
    let order = expected + expected.reversed()
    check(rows.count == order.count * 138, "Incomplete presentation run")
    for (index, pair) in order.enumerated() {
        let cycle = rows.filter { $0[0] == String(index) }
        check(cycle.count == 138 && cycle.allSatisfy { $0[1] == pair.0 && $0[2] == pair.1 }, "Invalid cycle")
        let stages = ["before"] + Array(repeating: "opening", count: 80) + ["shown"]
            + Array(repeating: "closing", count: 55) + ["closed"]
        check(cycle.map { String($0[3]) } == stages, "Invalid presentation order")
        for (a,b) in zip(cycle,cycle.dropFirst()) {
            check(number(a,4) < number(b,4) && number(a,6) <= number(b,6), "Clock or peak reset")
        }
        let peak = cycle[1...81].max { number($0,5) < number($1,5) }!
        let closing = cycle[82...].max { number($0,5) < number($1,5) }!
        let values = [mb(cycle[0],5), mb(peak,5), format(number(peak,4)),
                      mb(peak,8), mb(peak,9), mb(peak,10), mb(cycle[81],5),
                      mb(closing,5), mb(cycle[137],5), mb(cycle[137],6)]
        print("\(index),\(pair.0),\(pair.1)," + values.joined(separator: ","))
    }
}

func redraw(_ rows: [Row]) {
    let modes = ["full", "labels", "paused", "paused", "labels", "full"]
    check(rows.count == modes.count * 21, "Incomplete redraw run")
    print("block,mode,seconds,cpu_pct,interrupts_per_s,package_idle_per_s,interrupts,layouts,updates,plots,peak_MB")
    for (a, b) in zip(rows, rows.dropFirst()) where a[0] != b[0] {
        let gap = number(b,3) - number(a,3)
        check(gap > 0 && gap < 6, "Unexpected gap between blocks")
    }
    for (index, mode) in modes.enumerated() {
        let block = rows.filter { $0[0] == String(index) }
        check(block.count == 21 && block.allSatisfy { $0[1] == mode }, "Invalid block")
        for (i, row) in block.enumerated() {
            check(number(row,2) == Double(i), "Missing sample")
            if i == 0 { continue }
            let prior = block[i-1]
            let dt = number(row,3) - number(prior,3)
            check(dt > 0 && dt < 2, "Unexpected interval")
            for column in [4,5,6,8] {
                check(number(row,column) >= number(prior,column), "Counter reset")
            }
            // A skipped update or an unrelated repaint would bias the comparison.
            check(number(row,9) - number(prior,9) == 1, "Unexpected metric updates in block \(index)")
            let plots = number(row,10) - number(prior,10)
            check(plots == (mode == "full" ? 1 : 0), "Unexpected plot count in block \(index)")
        }
        func delta(_ col: Int) -> Double { number(block[20],col) - number(block[0],col) }
        let seconds = delta(3)
        let rates = [seconds, 100 * delta(4) / seconds, delta(5) / seconds, delta(6) / seconds]
        let counts = [5,8,9,10].map { String(Int(delta($0))) }
        let peak = block.map { number($0,7) }.max()! / 1e6
        let values = rates.map(format) + counts + [format(peak)]
        print("\(index),\(mode)," + values.joined(separator: ","))
    }
}

func idleSummary(_ phase: String, _ section: ArraySlice<Row>) {
    let first = section.first!, last = section.last!
    func delta(_ i: Int) -> Double { number(last,i) - number(first,i) }
    let seconds = delta(1)
    var area = 0.0
    for (a,b) in zip(section,section.dropFirst()) {
        let dt = number(b,1) - number(a,1)
        check(dt >= 2.9 && dt < 4, "Unexpected background cadence")
        area += dt * (number(a,3) + number(b,3)) / 2
    }
    let rates = [100 * delta(2) / seconds, delta(4) / seconds, delta(5) / seconds].map(format)
    let fields = [phase,format(seconds),String(section.count),format(area/seconds/1e6),mb(last,3)]
    print((fields + rates + [String(last[7]),format(number(last,8)),String(last[9]),String(last[10])]).joined(separator: ","))
}

func idle(_ rows: [Row], soak: Bool) {
    let phases = ["before", "once", "repeated", "later"]
    let order = rows.reduce(into: [String]()) { if $0.last != String($1[0]) { $0.append(String($1[0])) } }
    check(order == phases, "Unexpected idle phase order")
    check(number(rows[0],1) >= 9, "Incomplete idle warmup")
    for (a,b) in zip(rows,rows.dropFirst()) {
        check(number(b,1) > number(a,1) && number(b,2) >= number(a,2) &&
              number(b,4) >= number(a,4) && number(b,5) >= number(a,5), "Clock or counter reset")
    }
    print("phase,seconds,samples,mean_MB,end_MB,cpu_pct,interrupts_per_s,package_idle_per_s,history_points,history_span_s,cycles,prior_popover_alive")
    for (index, phase) in phases.enumerated() {
        let section = rows.filter { $0[0] == phase }
        let first = section.first!, last = section.last!
        let cycles = [0,1,6,6][index]
        let longWindow = soak && phase == "later"
        let target = longWindow ? 7200.0 : 60.0
        let seconds = number(last,1) - number(first,1)
        check(seconds >= target && seconds < target + 4, "Incomplete idle window")
        for row in section {
            check(number(row,9) == Double(cycles) && number(row,3) > 0 &&
                  (row[10] == "0" || row[10] == "1"), "Invalid idle sample")
            if soak {
                check(row[10] == "0", "Previous popover still alive")
                check(row[11] == "1" && row[12] == "1" && (row[13] == "0" || row[13] == "1"),
                      "Unexpected background task count")
            }
            // A valid run has gaps below 4 s. After warmup, even the oldest
            // retained point must be within one such gap of the 60 s cutoff.
            let points = number(row,7), span = number(row,8)
            check(points >= 1 && points.rounded() == points && span <= 60 &&
                  span <= 4 * (points - 1) && (number(row,1) < 64 || span >= 56),
                  "Incomplete idle history")
        }
        idleSummary(phase, section[...])
        if longWindow {
            // Share the boundary sample so each interval contributes exactly once.
            var start = 0
            for block in 1...8 {
                let boundary = number(first,1) + Double(block * 900)
                var end = start
                while end < section.count - 1 && number(section[end],1) < boundary { end += 1 }
                if block == 8 { end = section.count - 1 }
                idleSummary("later_\(block)", section[start...end])
                start = end
            }
        }
    }
}

func residency(_ rows: [Row]) {
    let stages = ["before","open","steady","closed","open","closed","open","closed","open","closed","settled"]
    let cycles = [0,1,1,1,2,2,3,3,4,4,4]
    let waits: [String: Double] = ["before":10, "open":3, "steady":20, "closed":7, "settled":12]
    check(rows.map { String($0[1]) } == stages, "Unexpected residency stages")
    let wrappers = number(rows[1],13)
    check(wrappers == 0 || wrappers == 1, "Invalid scroll view count")
    for (i, row) in rows.enumerated() {
        let stage = stages[i]
        let wait = waits[stage]!
        let dt = number(row,2) - (i == 0 ? 0 : number(rows[i-1],2))
        check(dt >= wait - 0.05 && dt < wait + 2, "Unexpected interval at row \(i+1)")
        check(row[0] == String(cycles[i]) && number(row,3) > 0 && number(row,7) >= number(row,3)
              && number(row,4) > 0 && number(row,11) > 0 && number(row,12) <= 60, "Invalid residency sample")
        _ = number(row,5)
        _ = number(row,6)
        let visible = stage == "open" || stage == "steady"
        check(number(row,13) == (visible ? wrappers : 0) && (number(row,10) > 0) == (stage == "open"),
              "Unexpected panel state")
        if i > 0 {
            for col in [7,8,9] {
                check(number(row,col) >= number(rows[i-1],col), "Counter reset")
            }
        }
    }
    check(number(rows[10],12) >= 55, "History too short")
    func delta(_ column: Int) -> Double { number(rows[2],column) - number(rows[1],column) }
    let warm = [4,6,8].map { number(rows[$0],10) }.sorted()[1]
    let times = [number(rows[1],10), warm, 100 * delta(8) / delta(2), delta(9) / delta(2)]
    let sizes = [mb(rows[0],3),mb(rows[1],3),mb(rows[2],3),mb(rows[10],3),mb(rows[10],4),mb(rows[10],7)]
    print("before_MB,open_MB,steady_MB,settled_MB,settled_heap_MB,peak_MB,cold_ms,warm_ms,cpu_pct,interrupts_per_s,scrollers")
    print((sizes + times.map(format) + [String(Int(wrappers))]).joined(separator: ","))
}

func attribution(_ rows: [Row]) {
    let order = ["before", "openingPeak", "shown", "closed", "settled",
                 "openingPeak", "shown", "closed", "settled", "later"]
    check(rows.map { String($0[2]) } == order, "Missing attribution stage")
    let mode = String(rows[0][0])
    check(["empty", "panel", "detached"].contains(mode), "Unknown mode")
    let window = mode == "detached" ? "0" : "1"
    for (i, row) in rows.enumerated() {
        let cycle = i == 0 ? 0 : i <= 4 ? 1 : 2
        check(row[0] == mode && row[1] == String(cycle), "Mixed attribution runs")
        check(number(row,4) > 0 && number(row,5) > 0 && number(row,8) >= number(row,4), "Invalid footprint")
        let peak = row[2] == "openingPeak"
        for col in 3..<(peak ? 11 : 22) { _ = number(row,col) }
        if i > 0 {
            check(number(row,3) > number(rows[i-1],3) && number(row,8) >= number(rows[i-1],8), "Clock or peak reset")
        }
        if peak {
            check(row[11...].allSatisfy { $0.isEmpty }, "Peak must only include simultaneous counters")
            continue
        }
        if row[2] == "shown" {
            check(row[16] == window && row[18] == window && row[17] == "1", "Wrong presentation")
            check(mode == "empty" ? row[19] == "1" : number(row,19) > 1, "Wrong view tree")
        } else {
            check(row[16...19].allSatisfy { $0 == "0" }, "Window, popover, controller or view still live")
        }
        check(number(row,20) >= 1 && number(row,21) <= 60, "Invalid history")
    }
    check(number(rows[9],21) >= 55, "History too short")
    func interval(_ a: Int, _ b: Int, _ range: Range<Double>) {
        check(range.contains(number(rows[b],3) - number(rows[a],3)), "Unexpected stage timing")
    }
    interval(8,9,15..<18)
    print("mode,cycle,peak_sample_MB,peak_minus_shown_MB,graphics_delta_MB,settled_minus_start_MB,heap_delta_MB,malloc_dirty_delta_MB,views_released")
    for (n, start) in [0,4].enumerated() {
        let peak = rows[start+1], shown = rows[start+2], settled = rows[start+4]
        interval(start,start+2,3..<6)
        interval(start+2,start+3,7..<10)
        interval(start+3,start+4,13..<16)
        func difference(_ a: Row, _ b: Row, _ col: Int) -> String {
            format((number(a,col) - number(b,col)) / 1e6)
        }
        let summary = [mode,String(n+1),mb(peak,4),difference(peak,shown,4),difference(peak,shown,6),
                       difference(settled,rows[0],4),difference(settled,rows[0],5),difference(settled,rows[0],13),
                       String(shown[19])]
        print(summary.joined(separator: ","))
    }
}

check(CommandLine.arguments.count == 2, "Usage: Inspect diagnostic.csv")
let data = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let lines = data.split(whereSeparator: \.isNewline)
check(lines.count >= 3 && lines.last == "# complete", "Incomplete measurement")
let rows = lines.dropFirst().dropLast().map { $0.split(separator: ",", omittingEmptySubsequences: false) }
let idleHeader = "phase,seconds,cpu_s,footprint,interrupts,package_idle,threads,points,span_s,cycles,prior_popover_alive"
let soakHeader = idleHeader + ",samplers,timers,reads"
if lines[0] == idleHeader || lines[0] == soakHeader {
    let soak = lines[0] == soakHeader
    check(rows.allSatisfy { $0.count == (soak ? 14 : 11) }, "Unexpected idle columns")
    idle(rows, soak: soak)
} else if lines[0] == "cycle,stage,seconds,footprint,heap,graphics,purgeable,lifetime_peak,cpu_s,interrupts,show_ms,history_points,history_span_s,scrollers" {
    check(rows.allSatisfy { $0.count == 14 }, "Unexpected residency columns")
    residency(rows)
} else if lines[0] == "mode,cycle,stage,seconds,footprint,heap,graphics,purgeable,peak,internal,compressed,blocks,allocated,malloc_dirty,untagged_dirty,other_dirty,popover,host,window,views,points,span_s" {
    check(rows.allSatisfy { $0.count == 22 }, "Unexpected attribution columns")
    attribution(rows)
} else if lines[0].hasPrefix("cycle,content,animation,stage,") {
    check(rows.allSatisfy { $0.count == 13 }, "Unexpected presentation columns")
    presentation(rows)
} else {
    check(lines[0].hasPrefix("block,mode,index,") && rows.allSatisfy { $0.count == 11 }, "Unexpected redraw columns")
    redraw(rows)
}
