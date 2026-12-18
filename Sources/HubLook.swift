// The look everything in Point's window shares: one ink colour at a few fixed strengths that
// follows the window's tint (white, or near-black on a light tint), the amber accent, and a
// 20-point margin. The list, the note and the box (AppKit) read the same values straight from
// StickyNoteController; the SwiftUI views (Today's panels, Week, the conversation, the chats)
// read them here and redraw when the look changes.

import SwiftUI

final class HubLook: ObservableObject {
    static let shared = HubLook()
    /// Where text starts on every tab and sheet.
    static let margin: CGFloat = 20
    /// The one corner for cards, fields and rows. Pills stay capsules.
    static let radius: CGFloat = 7
    /// The corner for buttons that used to be pills; round stays only for one-icon buttons and dots.
    static let pill: CGFloat = 7
    /// The type scale, in points before the text-size setting multiplies it.
    enum Size {
        static let display: CGFloat = 28   // the clock, a running timer
        static let title: CGFloat = 18     // what you are doing now
        static let body: CGFloat = 14      // reading text
        static let button: CGFloat = 12    // buttons and meta lines
        static let label: CGFloat = 11     // small caps labels
        static let reading: CGFloat = 15   // a chat's messages and answers
    }
    /// The chat's reading column: never wider than this, with this much room each side in a narrow window.
    static let column: CGFloat = 680
    static let columnMargin: CGFloat = 24
    /// Space above a section's label, as on the phone page.
    static let sectionGap: CGFloat = 22
    /// Space above and below the words in a list row.
    static let rowPad: CGFloat = 10
    /// The hairline between list rows.
    static let hairline: CGFloat = 0.06

    @Published private(set) var version = 0

    private init() {
        NotificationCenter.default.addObserver(forName: StickyNoteController.changed, object: nil, queue: .main) { [weak self] _ in
            self?.version += 1
        }
    }

    var ink: Color { Color(nsColor: StickyNoteController.ink) }
    var head: Color { ink.opacity(0.82) }      // headings
    var soft: Color { ink.opacity(0.74) }      // secondary text
    var faint: Color { ink.opacity(0.3) }      // marks that should recede
    var fill: Color { ink.opacity(0.12) }      // fields, rules and cards
    var line: Color { ink.opacity(HubLook.hairline) }   // the hairline between rows
    /// Secondary text inside a card. The card's fill lifts the ground under it, so `soft` there
    /// would read too faint.
    var softOnFill: Color { ink.opacity(0.8) }
    var accent: Color { Color(nsColor: StickyNoteController.accent) }
    /// The window's typeface, as SwiftUI names it.
    var design: Font.Design {
        switch StickyNoteController.typeface { case .rounded: .rounded; case .plain: .default; case .serif: .serif; case .mono: .monospaced }
    }
}

/// A small amber dot that breathes: something is on its way.
struct PulseDot: View {
    var size: CGFloat = 8
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        Circle().fill(look.accent).frame(width: size, height: size)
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

/// A section's label, the one heading style everywhere: small, bold capitals, spaced out, in the
/// heading strength of the ink.
struct HubLabel: View {
    let text: String
    var scale: Double = 1
    @ObservedObject private var look = HubLook.shared

    init(_ text: String, scale: Double = 1) { self.text = text; self.scale = scale }

    var body: some View {
        Text(text.uppercased()).kerning(1.0)
            .font(.system(size: HubLook.Size.label * scale, weight: .bold))
            .foregroundStyle(look.head)
    }
}
