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
            for column in [4,5,6,8,9,10] {
                check(number(row,column) >= number(prior,column), "Counter reset")
            }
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

func idle(_ rows: [Row]) {
    let phases = ["before", "once", "repeated", "later"]
    let order = rows.reduce(into: [String]()) { if $0.last != String($1[0]) { $0.append(String($1[0])) } }
    check(order == phases, "Unexpected idle phase order")
    for (a,b) in zip(rows,rows.dropFirst()) {
        check(number(b,1) > number(a,1) && number(b,2) >= number(a,2) &&
              number(b,4) >= number(a,4) && number(b,5) >= number(a,5), "Clock or counter reset")
    }
    print("phase,seconds,samples,mean_MB,end_MB,cpu_pct,interrupts_per_s,package_idle_per_s,history_points,history_span_s,cycles,prior_popover_alive")
    for (index, phase) in phases.enumerated() {
        let section = rows.filter { $0[0] == phase }
        let first = section.first!, last = section.last!
        let cycles = [0,1,6,6][index]
        func delta(_ i: Int) -> Double { number(last,i) - number(first,i) }
        let seconds = delta(1)
        check(seconds >= 60 && seconds < 64 && number(last,8) >= 56, "Incomplete idle window")
        var area = 0.0
        for row in section {
            check(number(row,9) == Double(cycles) && number(row,7) > 0 && number(row,8) <= 60 &&
                  number(row,3) > 0 && number(row,10) <= 1, "Invalid idle sample")
        }
        for (a,b) in zip(section,section.dropFirst()) {
            let dt = number(b,1) - number(a,1)
            check(dt >= 2.9 && dt < 4, "Unexpected background cadence")
            area += dt * (number(a,3) + number(b,3)) / 2
        }
        let rates = [100 * delta(2) / seconds, delta(4) / seconds, delta(5) / seconds].map(format)
        let fields = [phase,format(seconds),String(section.count),format(area/seconds/1e6),mb(last,3)]
        print((fields + rates + [String(last[7]),format(number(last,8)),String(cycles),String(last[10])]).joined(separator: ","))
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

check(CommandLine.arguments.count == 2, "Usage: Inspect diagnostic.csv")
let data = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let lines = data.split(whereSeparator: \.isNewline)
check(lines.count >= 3 && lines.last == "# complete", "Incomplete measurement")
let rows = lines.dropFirst().dropLast().map { $0.split(separator: ",", omittingEmptySubsequences: false) }
if lines[0].hasPrefix("phase,seconds,cpu_s,footprint,interrupts,") {
    check(rows.allSatisfy { $0.count == 11 }, "Unexpected idle columns")
    idle(rows)
} else if lines[0] == "cycle,stage,seconds,footprint,heap,graphics,purgeable,lifetime_peak,cpu_s,interrupts,show_ms,history_points,history_span_s,scrollers" {
    check(rows.allSatisfy { $0.count == 14 }, "Unexpected residency columns")
    residency(rows)
} else if lines[0].hasPrefix("cycle,content,animation,stage,") {
    check(rows.allSatisfy { $0.count == 13 }, "Unexpected presentation columns")
    presentation(rows)
} else {
    check(lines[0].hasPrefix("block,mode,index,") && rows.allSatisfy { $0.count == 11 }, "Unexpected redraw columns")
    redraw(rows)
}
