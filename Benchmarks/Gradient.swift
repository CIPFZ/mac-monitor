// Render only the chart fill on a transparent bitmap. No window or live data.
import AppKit

@main @MainActor
enum Gradient {
    static func main() {
        let mode = CommandLine.arguments.last!
        precondition(["cg", "masked"].contains(mode))
        print("appearance,color,destination,scale,max_delta,mean_delta,alpha_max_delta")
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: theme)!.performAsCurrentDrawingAppearance {
                for (title, color) in [("blue", NSColor.systemBlue), ("cyan", NSColor.systemCyan)] {
                    for (name, target) in [("sRGB", CGColorSpace.sRGB), ("displayP3", CGColorSpace.displayP3)] {
                        for scale in [1, 2] {
                            let space = CGColorSpace(name: target)!
                            let old = image("original", color, space, scale)
                            let next = image(mode, color, space, scale)
                            let diff = zip(old, next).map { abs(Int($0) - Int($1)) }
                            let alpha = stride(from: 3, to: diff.count, by: 4).map { diff[$0] }.max()!
                            let mean = Double(diff.reduce(0, +)) / Double(diff.count)
                            print("\(theme.rawValue),\(title),\(name),\(scale),\(diff.max()!),\(mean),\(alpha)")
                        }
                    }
                }
            }
        }
    }

    private static func image(_ mode: String, _ color: NSColor, _ space: CGColorSpace, _ scale: Int) -> [UInt8] {
        let w = 286 * scale, h = 52 * scale
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let end = CGPoint(x: 0, y: 51)
        switch mode {
        case "original":
            let g = NSGradient(starting: color.withAlphaComponent(0.34), ending: color.withAlphaComponent(0.03))!
            g.draw(from: .zero, to: end, options: [])
        case "cg":
            let fill = color.cgColor
            let colors = [fill.copy(alpha: 0.34)!, fill.copy(alpha: 0.03)!] as CFArray
            let gradient = CGGradient(colorsSpace: fill.colorSpace, colors: colors, locations: nil)!
            ctx.drawLinearGradient(gradient, start: .zero, end: end, options: [])
        default:
            let length = 51 * scale
            let ramp = (0..<length).map { index -> UInt8 in
                let fraction = (Double(index) + 0.5) / Double(length)
                return UInt8(((1 - (0.03 + fraction * 0.31)) * 255).rounded())
            }
            let provider = CGDataProvider(data: Data(ramp) as CFData)!
            let mask = CGImage(maskWidth: 1, height: length, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: 1, provider: provider, decode: nil, shouldInterpolate: false)!
            let rect = CGRect(x: 0, y: 0, width: 286, height: 51)
            ctx.clip(to: rect, mask: mask)
            ctx.setFillColor(color.cgColor)
            ctx.fill(rect)
        }
        let result = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w*h*4))
        precondition(result.max()! > 70)
        return result
    }
}
