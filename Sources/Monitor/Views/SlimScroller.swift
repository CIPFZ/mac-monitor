import AppKit

/// Keep AppKit's hit testing, dragging and fade animations at their normal size.
final class SlimScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard !knob.isEmpty, knobProportion < 1 else { return }
        let width = min(3, knob.width)
        let bar = NSRect(x: (knob.midX - width / 2).rounded(), y: knob.minY,
                         width: width, height: knob.height)
        NSColor.secondaryLabelColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
    }
}

class TopDownView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
func makeScrollView(document: NSView) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasHorizontalScroller = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.verticalScroller = SlimScroller()
    scroll.documentView = document
    return scroll
}

extension NSView {
    @discardableResult
    func label(_ text: String, _ frame: NSRect, size: CGFloat = 14,
               weight: NSFont.Weight = .regular, secondary: Bool = false,
               trailing: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.alignment = trailing ? .right : .left
        field.lineBreakMode = .byTruncatingMiddle
        field.maximumNumberOfLines = 1
        let height = ceil(field.fittingSize.height)
        field.frame = NSRect(x: frame.minX, y: (frame.midY - height / 2).rounded(),
                             width: frame.width, height: height)
        addSubview(field)
        return field
    }

    func symbol(_ name: String, x: CGFloat, centerY: CGFloat, size: CGFloat = 17) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let icon = NSImageView(image: image)
        icon.symbolConfiguration = .init(pointSize: size, weight: .regular)
        icon.contentTintColor = .labelColor
        let width: CGFloat = size > 18 ? 31 : 21
        icon.frame = NSRect(x: x, y: centerY - 12, width: width, height: 24)
        icon.setAccessibilityElement(false)
        icon.cell?.setAccessibilityElement(false)
        addSubview(icon)
    }
}
