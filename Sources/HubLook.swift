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

    @Published private(set) var version = 0

    private init() {
        NotificationCenter.default.addObserver(forName: StickyNoteController.changed, object: nil, queue: .main) { [weak self] _ in
            self?.version += 1
        }
    }

    var ink: Color { Color(nsColor: StickyNoteController.ink) }
    var head: Color { ink.opacity(0.82) }      // headings
    var soft: Color { ink.opacity(0.66) }      // secondary text
    var faint: Color { ink.opacity(0.3) }      // marks that should recede
    var fill: Color { ink.opacity(0.12) }      // fields, rules and cards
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
