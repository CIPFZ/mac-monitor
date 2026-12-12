import AppKit

struct HistoryPaths {
    let line = CGMutablePath()
    let area = CGMutablePath()
    let dots = CGMutablePath()

    init(_ history: CPUHistory, size: CGSize) {
        let bottom = size.height - 1
        func location(_ point: CPUHistory.Point) -> CGPoint {
            CGPoint(x: size.width * (1 - (history.time - point.time) / CPUHistory.duration),
                    y: bottom - point.fraction * (bottom - 1))
        }
        var remaining = history.points[...]
        while let first = remaining.first {
            let run = remaining.prefix { $0.segment == first.segment }
            let start = location(first)
            if run.count == 1 {
                dots.addEllipse(in: CGRect(x: start.x - 2, y: start.y - 2, width: 4, height: 4))
            } else {
                let path = CGMutablePath()
                path.move(to: start)
                for value in run.dropFirst() { path.addLine(to: location(value)) }
                line.addPath(path)
                let end = location(run.last ?? first)
                path.addLine(to: CGPoint(x: end.x, y: bottom))
                path.addLine(to: CGPoint(x: start.x, y: bottom))
                path.closeSubpath()
                area.addPath(path)
            }
            remaining = remaining.dropFirst(run.count)
        }
    }
}

@MainActor
final class HistoryPlot: NSView {
    var history = CPUHistory() {
        didSet { needsDisplay = true }
    }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if history.points.isEmpty {
            let text = NSAttributedString(string: "正在采样…", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor
            ])
            text.draw(at: CGPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - text.size().height / 2))
            return
        }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color: NSColor = dark ? .systemCyan : .systemBlue
        let paths = HistoryPaths(history, size: bounds.size)
        if !paths.area.isEmpty, let gradient = NSGradient(starting: color.withAlphaComponent(0.34),
                                                         ending: color.withAlphaComponent(0.03)) {
            context.saveGState()
            context.addPath(paths.area)
            context.clip()
            gradient.draw(from: .zero, to: CGPoint(x: 0, y: bounds.height - 1), options: [])
            context.restoreGState()
        }
        color.setStroke()
        context.setLineWidth(1.55)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(paths.line)
        context.strokePath()
        color.setFill()
        context.addPath(paths.dots)
        context.fillPath()
    }
}

final class Meter: NSView {
    var tint: NSColor = .controlAccentColor
    var fraction: Double? {
        didSet {
            if width(for: oldValue) != width(for: fraction) { needsDisplay = true }
        }
    }

    private func width(for fraction: Double?) -> CGFloat {
        guard let fraction, fraction > 0 else { return 0 }
        let scale = window?.backingScaleFactor ?? 1
        return max(2, (min(fraction, 1) * bounds.width * scale).rounded() / scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.labelColor.withAlphaComponent(0.11).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let used = width(for: fraction)
        guard used > 0 else { return }
        tint.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: used, height: bounds.height),
                     xRadius: radius, yRadius: radius).fill()
    }
}
