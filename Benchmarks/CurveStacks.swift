// Counts only one specific ColorSync table signature in malloc_history 2.0.
// Use the matched node once, not every ancestor that includes the same bytes.
import Foundation

enum InputError: Error { case usage, incomplete, unknownFormat, nestedMatch }

let keys = ["glyph", "gradient", "shading", "image", "conversion", "gamut", "other"]
let patterns = ["CGContextDelegateDrawGlyphs ", "CGGradientApplyWithBlock ", "ripc_DrawShading ",
                "img_image ", "CGColorSpaceCreateConversionCurve ", "colorGamut]"]

func readTree(_ url: URL) throws -> [Int] {
    let text = try String(contentsOf: url, encoding: .utf8)
    guard text.contains("malloc_history Report Version:  2.0"),
          text.contains("Identifier:      local.monitor.Stacks"),
          let start = text.range(of: "Call graph:\n")?.upperBound,
          let end = text.range(of: "\nBinary Images:")?.lowerBound, start < end else {
        throw InputError.unknownFormat
    }
    var hits = Array(repeating: 0, count: keys.count)
    var path: [(depth: Int, key: Int?, match: Bool)] = []
    for line in text[start..<end].split(separator: "\n") {
        guard let first = line.utf8.firstIndex(where: { (48...57).contains($0) }) else { continue }
        let depth = line.utf8.distance(from: line.startIndex, to: first)
        while let parent = path.last, parent.depth >= depth { path.removeLast() }
        let node = line[first...]
        let match = node.hasPrefix("3 (816K) CMMParaCurveTag::MakeInvertedTRC(")
            || node.hasPrefix("3 (816K) CMMParaCurveTag::MakeTRC(")
        if match && node.contains("(in ColorSync)") {
            guard !path.contains(where: { $0.match }) else { throw InputError.nestedMatch }
            let key = path.reversed().first(where: { $0.key != nil })?.key ?? keys.count - 1
            hits[key] += 1
        }
        let key = patterns.firstIndex { node.contains($0) }
        path.append((depth, key, match))
    }
    return hits
}

guard CommandLine.arguments.count == 2 else { throw InputError.usage }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("complete").path) else {
    throw InputError.incomplete
}
let before = try readTree(folder.appendingPathComponent("before.txt"))
let after = try readTree(folder.appendingPathComponent("settled.txt"))
print("path,before_groups,settled_groups,delta_KiB")
for i in keys.indices {
    print("\(keys[i]),\(before[i]),\(after[i]),\((after[i]-before[i])*816)")
}
