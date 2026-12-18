// The window's header buttons (Record, Chat, Plan today, the view, New, Earlier, Close), drawn
// by hand like the phone page's buttons: a quiet rounded rectangle in the ink fill, the words and symbols in
// ink, no bezel. A symbol on its own gets a circle. On (Chat open, Earlier showing) and pressed
// read stronger, the pointer over it a little stronger. A symbol drawn in its own colours (the
// red record circle) keeps them.

import AppKit

final class HeaderButton: NSButton {
    private var hovered = false
    private var tracking: NSTrackingArea?

    override var font: NSFont? { didSet { needsDisplay = true } }

    private var textFont: NSFont { font ?? .systemFont(ofSize: 11) }
    private var lineHeight: CGFloat { ceil(textFont.ascender - textFont.descender) }
    private var symbolHeight: CGFloat { round(textFont.pointSize * 1.08) }   // 14 beside 13-point words
    private var hasTitle: Bool { !title.isEmpty }

    private var symbolSize: NSSize {
        guard let image, image.size.height > 0 else { return .zero }
        return NSSize(width: round(image.size.width * symbolHeight / image.size.height), height: symbolHeight)
    }

    private var titleSize: NSSize {
        hasTitle ? (title as NSString).size(withAttributes: [.font: weightedFont]) : .zero
    }
    private var weightedFont: NSFont { StickyNoteController.font(textFont.pointSize, .medium) }

    override func sizeToFit() {
        isBordered = false
        // 28 tall at the plain text size, 12 each side of the words.
        let h = max(lineHeight, symbolHeight) + 12
        let symbolOn = image != nil && (imagePosition != .noImage)
        if !hasTitle && symbolOn {
            setFrameSize(NSSize(width: h, height: h))
        } else {
            let gap: CGFloat = symbolOn && hasTitle ? 4 : 0
            let w = ceil(titleSize.width) + (symbolOn ? symbolSize.width + gap : 0) + 2 * HubLook.Space.m
            setFrameSize(NSSize(width: w, height: h))
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = StickyNoteController.ink
        let on = state == .on
        let strength: CGFloat = isHighlighted ? 0.26 : on ? 0.22 : hovered ? 0.17 : 0.12
        // A symbol alone is a circle; anything with words is a rectangle with the window's small corner.
        let r = bounds.width <= bounds.height + 0.5 ? bounds.height / 2 : min(HubLook.pill, bounds.height / 2)
        let shape = NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r)
        if Ice.on {
            // Ice tangerine: the field colour at rest, the hairline under the pointer or when on.
            (!isEnabled ? StickyNoteController.field.withAlphaComponent(0.5)
                : isHighlighted ? ink.withAlphaComponent(0.2)
                : on || hovered ? StickyNoteController.hairline : StickyNoteController.field).setFill()
        } else {
            ink.withAlphaComponent(isEnabled ? strength : 0.06).setFill()
        }
        shape.fill()

        let symbolOn = image != nil && imagePosition != .noImage
        let s = symbolOn ? symbolSize : .zero
        let t = titleSize
        let gap: CGFloat = symbolOn && hasTitle ? 4 : 0
        let total = s.width + gap + ceil(t.width)
        var x = floor((bounds.width - total) / 2)
        if symbolOn, let image {
            let r = NSRect(x: x, y: floor((bounds.height - s.height) / 2), width: s.width, height: s.height)
            (image.isTemplate ? Self.tinted(image, ink, size: s) : image)
                .draw(in: r, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.4, respectFlipped: true, hints: nil)
            x += s.width + gap
        }
        if hasTitle {
            let colour = ink.withAlphaComponent(isEnabled ? 1 : 0.4)
            (title as NSString).draw(at: NSPoint(x: x, y: floor((bounds.height - t.height) / 2)),
                                     withAttributes: [.font: weightedFont, .foregroundColor: colour])
        }
    }

    private static func tinted(_ image: NSImage, _ colour: NSColor, size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { r in
            image.draw(in: r)
            colour.set()
            r.fill(using: .sourceAtop)
            return true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
