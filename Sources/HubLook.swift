// The look everything in Point's window shares: Ice tangerine's tokens by default (IceLook.swift),
// or for other themes one ink colour at a few fixed strengths that follows the window's tint
// (white, or near-black on a light tint) and the amber accent; and a
// 20-point margin. The list, the note and the box (AppKit) read the same values straight from
// StickyNoteController; the SwiftUI views (Today's panels, Week, the conversation, the chats)
// read them here and redraw when the look changes.

import SwiftUI

final class HubLook: ObservableObject {
    static let shared = HubLook()
    /// Where text starts on every tab and sheet.
    static let margin: CGFloat = 20

    // ─── The design system ───────────────────────────────────────────────────
    // Few sizes with clear jumps, three weights, one spacing grid in fours, and a corner scale
    // where an inner corner is the outer one minus the padding between them. Views use these
    // names, not loose numbers.

    /// The type scale (about 1.25 between steps), in points before the text-size setting multiplies it.
    enum Size {
        static let label: CGFloat = 11      // section labels, tiny counts
        static let secondary: CGFloat = 13  // buttons, meta lines, captions
        static let body: CGFloat = 15       // reading text, rows, the box
        static let title: CGFloat = 20      // what you are doing now, a sheet's title
        static let display: CGFloat = 28    // the clock, a running timer
        /// Old names, kept so every view lands on a step.
        static let button: CGFloat = secondary
        static let reading: CGFloat = body
    }
    /// Three weights only: regular for reading, medium for buttons and rows that need weight,
    /// semibold for titles, labels and the clock. Nothing bold or heavy.
    enum Weight {
        static let body: Font.Weight = .regular
        static let control: Font.Weight = .medium
        static let title: Font.Weight = .semibold
    }
    /// Extra space between lines, on top of the font's own (about 1.2): body text reads at about
    /// 1.45 times its size, titles at about 1.2.
    static func leading(_ size: CGFloat) -> CGFloat { (size * 0.25).rounded() }
    static func titleLeading(_ size: CGFloat) -> CGFloat { 0 }
    /// The spacing grid, in fours. Inside a group is smaller than between groups.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8      // between related things, a label and what it names
        static let m: CGFloat = 12     // card padding
        static let l: CGFloat = 16     // between groups, the main card's padding
        static let xl: CGFloat = 24    // between sections
        static let xxl: CGFloat = 32
    }
    /// The corner scale. An inner corner is the outer one minus the padding between them, never under 4.
    enum Corner {
        // Ice tangerine: one corner, 7, on everything but the window.
        static let small: CGFloat = 7    // chips, inline code, tiny marks
        static let medium: CGFloat = 7   // buttons, fields, rows, pills
        static let large: CGFloat = 7    // cards and chat bubbles
        static let window: CGFloat = 10  // the window and the chat composer
        static func inner(_ outer: CGFloat, padding: CGFloat) -> CGFloat { max(outer - padding, 4) }
    }
    /// Controls: text and icon buttons are 28 tall, fields 32, an icon button's symbol 14.
    static let control: CGFloat = 28
    static let icon: CGFloat = 14
    static let field: CGFloat = 32
    /// Card corners (an old name: cards, the box, rows' fills).
    static let radius: CGFloat = Corner.large
    /// Buttons' corner: round stays only for one-icon buttons and dots.
    static let pill: CGFloat = Corner.medium
    /// The chat's reading column at the plain text size: about 70 characters of body text. It
    /// grows with the text size (`column(scale)`), and keeps this much room each side in a narrow window.
    static let column: CGFloat = 560
    static func column(_ scale: Double) -> CGFloat { column * max(1, CGFloat(scale)) }
    static let columnMargin: CGFloat = 24
    /// Space above a section's label.
    static let sectionGap: CGFloat = Space.xl
    /// Space above and below the words in a list row (rows end up at least 32 tall).
    static let rowPad: CGFloat = Space.s
    /// The hairline between list rows.
    static let hairline: CGFloat = 0.08

    @Published private(set) var version = 0

    private init() {
        NotificationCenter.default.addObserver(forName: StickyNoteController.changed, object: nil, queue: .main) { [weak self] _ in
            self?.version += 1
        }
    }

    // In Ice tangerine (IceLook.swift) these come from its day or night set; other themes keep
    // one ink at fixed strengths.
    var ink: Color { Color(nsColor: StickyNoteController.ink) }
    var head: Color { ink.opacity(Ice.on ? 0.9 : 0.82) }      // headings
    var soft: Color { Ice.on ? Color(nsColor: Ice.now.soft) : ink.opacity(0.74) }      // secondary text
    var faint: Color { Ice.on ? Color(nsColor: Ice.now.faint) : ink.opacity(0.3) }      // marks that should recede
    var fill: Color { Color(nsColor: StickyNoteController.field) }      // fields, rules and cards
    var line: Color { Color(nsColor: StickyNoteController.hairline) }   // the hairline between rows
    /// Secondary text inside a card. The card's fill lifts the ground under it, so `soft` there
    /// would read too faint.
    var softOnFill: Color { Ice.on ? Color(nsColor: Ice.now.soft) : ink.opacity(0.8) }
    /// Links, the caret, what needs attention: the main colour in Ice tangerine, amber elsewhere.
    var accent: Color { Color(nsColor: StickyNoteController.accent) }
    /// The tangerine spark, used sparingly (tab underline, recording, a chat waiting on you, one
    /// primary action). Amber in other themes.
    var spark: Color { Color(nsColor: StickyNoteController.spark) }
    /// Toggles, checked boxes, selection.
    var primary: Color { Color(nsColor: StickyNoteController.primary) }
    /// A filled (primary) button and the words on it.
    var buttonFill: Color { Color(nsColor: StickyNoteController.buttonFill) }
    var onButton: Color { Color(nsColor: StickyNoteController.onButton) }
    /// A step above a card: a secondary button's fill, a picked row, a hovered or chosen item.
    var lift: Color { Ice.on ? Color(nsColor: Ice.now.lift) : ink.opacity(0.16) }
    var ground: Color { Color(nsColor: StickyNoteController.ground ?? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)) }
    /// The window's typeface, as SwiftUI names it. nil for the Newsreader pair: a font design set
    /// on a view replaces even a named font with the system's, so the pair sets none.
    var design: Font.Design? {
        if HubFonts.active { return nil }
        switch StickyNoteController.typeface { case .rounded: return .rounded; case .plain, .pair: return .default; case .serif: return .serif; case .mono: return .monospaced }
    }
}

/// A small amber dot that breathes: something is on its way.
struct PulseDot: View {
    var size: CGFloat = 8
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        Circle().fill(look.spark).frame(width: size, height: size)
            .opacity(dim ? 0.3 : 1)
            .onAppear {
                guard !still else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// A plain button that answers the pointer: its fill lifts a little under the pointer (about ink
/// 0.16 over a card's 0.12) and dims while pressed. `shape` is the button's own outline.
struct HubButton: ButtonStyle {
    var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: HubLook.radius))

    func makeBody(configuration: Configuration) -> some View { Lift(configuration: configuration, shape: shape) }

    private struct Lift: View {
        let configuration: Configuration
        let shape: AnyShape
        @State private var hover = false
        @ObservedObject private var look = HubLook.shared
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .overlay(shape.fill(look.ink.opacity(hover && enabled ? 0.05 : 0)).allowsHitTesting(false))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .onHover { hover = $0 }
        }
    }
}

extension ButtonStyle where Self == HubButton {
    static var hub: HubButton { HubButton() }
    static var hubCapsule: HubButton { HubButton(shape: AnyShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))) }
    static var hubCircle: HubButton { HubButton(shape: AnyShape(Circle())) }
}

/// A section's label, the one heading style everywhere: 11 semibold capitals, spaced 0.06 em, in
/// soft ink. It sits 8 above what it names (Space.s) and 24 under what came before (sectionGap).
struct HubLabel: View {
    let text: String
    var scale: Double = 1
    @ObservedObject private var look = HubLook.shared

    init(_ text: String, scale: Double = 1) { self.text = text; self.scale = scale }

    var body: some View {
        Text(text.uppercased()).kerning(HubLook.Size.label * scale * (Ice.on ? 0.09 : 0.06))
            .font(.hub(size: HubLook.Size.label * scale, weight: Ice.on ? HubLook.Weight.control : HubLook.Weight.title))
            .foregroundStyle(Ice.on ? look.faint : look.soft)
    }
}
