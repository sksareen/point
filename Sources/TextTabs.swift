// The window's tabs as plain words: the one in front in full ink and semibold with a small accent
// dot under it (tangerine in Ice tangerine), the others in soft ink. No bezel. It answers to the same members the header used
// on NSSegmentedControl (selectedSegment, sizeToFit, font, controlSize, target and action), so
// the code around it did not have to change.

import AppKit

final class TextTabs: NSControl {
    /// Changes when a tab comes or goes (Meetings, after the first one).
    var labels: [String] { didSet { needsDisplay = true } }
    /// Called with the new order after a word is dragged to another place in the row.
    var reordered: (([String]) -> Void)?
    /// False for a row whose words keep their places (the second row under the tabs).
    var movable = true
    /// The word being dragged, drawn under the cursor while the others make room.
    private var dragging: (index: Int, x: CGFloat)?
    /// Space between two words.
    private var gap: CGFloat { round(font!.pointSize * 1.2) }
    private static let dot: CGFloat = 4
    private var hovered: Int?
    private var tracking: NSTrackingArea?

    var selectedSegment = 0 {
        didSet { needsDisplay = true; setAccessibilityValue(labels.indices.contains(selectedSegment) ? labels[selectedSegment] : nil) }
    }

    private var tabFont = NSFont.systemFont(ofSize: 11)
    override var font: NSFont? {
        get { tabFont }
        set { tabFont = newValue ?? .systemFont(ofSize: 11); needsDisplay = true }
    }

    init(labels: [String], target: AnyObject?, action: Selector?) {
        self.labels = labels
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Tabs")
        toolTip = "Switch tabs (\u{21E7}\u{21E5} for the next one)"
        NotificationCenter.default.addObserver(forName: StickyNoteController.changed, object: nil, queue: .main) { [weak self] _ in
            self?.needsDisplay = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Each word measured at the selected weight, so the row doesn't shift as the selection moves.
    /// In the Newsreader pair (Ice tangerine) the tabs are Hanken Grotesk: Medium for the one in
    /// front, Regular for the others, with a tangerine underline under the one in front.
    private var boldFont: NSFont {
        HubFonts.sans(round(tabFont.pointSize * 1.18), 500) ?? NSFont.systemFont(ofSize: tabFont.pointSize, weight: .semibold)
    }
    private var restFont: NSFont { HubFonts.sans(round(tabFont.pointSize * 1.18), 400) ?? tabFont }
    private var widths: [CGFloat] {
        labels.map { ceil(($0 as NSString).size(withAttributes: [.font: boldFont]).width) }
    }
    private var lineHeight: CGFloat { ceil(boldFont.ascender - boldFont.descender) }

    override func sizeToFit() {
        let w = widths.reduce(0, +) + gap * CGFloat(max(0, labels.count - 1))
        setFrameSize(NSSize(width: w, height: lineHeight + 3 + Self.dot + 1))
    }

    private func spans() -> [ClosedRange<CGFloat>] {
        var x: CGFloat = 0
        return widths.map { w in defer { x += w + gap }; return x...(x + w) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = StickyNoteController.ink
        for (i, slot) in spans().enumerated() {
            var span = slot
            if let dragging, dragging.index == i {
                span = dragging.x...(dragging.x + slot.upperBound - slot.lowerBound)
            }
            let on = i == selectedSegment
            let rest = i == hovered ? ink.withAlphaComponent(0.9) : StickyNoteController.inkFaint
            let colour = on ? ink : rest
            let attrs: [NSAttributedString.Key: Any] = [.font: on ? boldFont : restFont, .foregroundColor: colour]
            let word = labels[i] as NSString
            let size = word.size(withAttributes: attrs)
            word.draw(at: NSPoint(x: span.lowerBound + floor((span.upperBound - span.lowerBound - size.width) / 2), y: 0), withAttributes: attrs)
            if on {
                // The tangerine underline, the width of the word, as on the phone page.
                StickyNoteController.spark.setFill()
                NSRect(x: span.lowerBound + floor((span.upperBound - span.lowerBound - size.width) / 2), y: lineHeight + 3,
                       width: ceil(size.width), height: 1.5).fill()
            }
        }
    }

    private func index(at point: NSPoint) -> Int? {
        let half = gap / 2
        return spans().firstIndex { ($0.lowerBound - half)...($0.upperBound + half) ~= point.x }
    }

    /// A click picks a tab. Press and drag a word sideways to move it: the others make room as
    /// it passes them, and letting go keeps the new order.
    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard var at = index(at: start), let window else { return }
        let wasSelected = labels.indices.contains(selectedSegment) ? labels[selectedSegment] : nil
        let grab = start.x - spans()[at].lowerBound
        var moved = false
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(e.locationInWindow, from: nil)
            if e.type == .leftMouseUp { break }
            if !moved, !movable || abs(p.x - start.x) < 4 { continue }
            if !moved { moved = true; NSCursor.closedHand.push() }
            // Where the word would go: the slot whose middle the dragged word's middle is nearest.
            let mid = p.x - grab + widths[at] / 2
            let to = spans().enumerated().min { abs(($0.element.lowerBound + $0.element.upperBound) / 2 - mid) < abs(($1.element.lowerBound + $1.element.upperBound) / 2 - mid) }?.offset ?? at
            if to != at {
                labels.insert(labels.remove(at: at), at: to)
                at = to
            }
            if let wasSelected, let i = labels.firstIndex(of: wasSelected) { selectedSegment = i }
            dragging = (at, p.x - grab)
            needsDisplay = true
        }
        guard moved else {
            selectedSegment = at
            sendAction(action, to: target)
            return
        }
        NSCursor.pop()
        dragging = nil
        needsDisplay = true
        reordered?(labels)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        if i != hovered { hovered = i; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) { hovered = nil; needsDisplay = true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
