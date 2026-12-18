// Correct what dictation heard, from the chat. Select words in one of your own messages and a
// small box comes up beside them with those words in it: type what you actually said and press
// Return. The message is fixed in place, and the change is saved as a replacement
// (replacements.txt) so the next dictation gets it right. Right-click → Correct what I said… does
// the same. Point's replies are not corrected here: this is for your voice input.

import AppKit
import SwiftUI

enum SpeechFix {
    /// Saves what was heard and what was meant as replacements, the way a fixed capture does
    /// (Correction.learn: short runs only, never an everyday word on its own). Returns what was
    /// learned; empty when the change was fixed in the message only.
    @discardableResult
    static func remember(heard: String, right: String) -> [(heard: String, right: String)] {
        let known = Set(Replacements.load().map { $0.heard.lowercased() })
        var added = Correction.learn(heard: heard, corrected: right).filter { !known.contains($0.heard.lowercased()) }
        // One word picked on purpose and not a dictionary word: the learn filter already allows it.
        // A selection that learn() splits into nothing (say a whole rewrite) teaches nothing.
        var seen = Set<String>()
        added = added.filter { seen.insert($0.heard.lowercased()).inserted }
        guard !added.isEmpty else { return [] }
        var text = (try? String(contentsOf: Replacements.url, encoding: .utf8)) ?? ""
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += added.map { "\($0.heard) => \($0.right)\n" }.joined()
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        try? text.write(to: Replacements.url, atomically: true, encoding: .utf8)
        return added
    }
}

/// Your message as selectable text that offers a correction for what you select.
struct CorrectableText: NSViewRepresentable {
    let text: String
    let size: CGFloat
    /// The selected words and what you typed instead. Returns a line saying what happened.
    let onCorrect: (NSRange, String) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FixTextView {
        let tv = FixTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.isRichText = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return tv
    }

    func updateNSView(_ tv: FixTextView, context: Context) {
        context.coordinator.parent = self
        let para = NSMutableParagraphStyle()
        para.lineSpacing = HubLook.leading(size)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: StickyNoteController.font(size), .foregroundColor: StickyNoteController.ink, .paragraphStyle: para,
        ]
        if tv.string != text || tv.font?.pointSize != size || tv.textColor != StickyNoteController.ink {
            tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attrs))
        }
        tv.selectedTextAttributes = [.backgroundColor: StickyNoteController.primary.withAlphaComponent(0.35)]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: FixTextView, context: Context) -> CGSize? {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        let width = proposal.width ?? 400
        // As wide as the words need, up to the space offered, so a short message stays a short bubble.
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let w = min(width, ceil(used.width) + 1)
        tc.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        return CGSize(width: w, height: ceil(lm.usedRect(for: tc).height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CorrectableText
        private var popover: NSPopover?
        private var pending: DispatchWorkItem?

        init(_ parent: CorrectableText) { self.parent = parent }

        /// After the mouse is let go on a selection, the box comes up beside it.
        func textViewDidChangeSelection(_ note: Notification) {
            guard let tv = note.object as? FixTextView else { return }
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv else { return }
                if NSEvent.pressedMouseButtons != 0 { self.textViewDidChangeSelection(note); return }
                let r = tv.selectedRange()
                guard r.length > 0, (tv.string as NSString).substring(with: r).contains(where: { $0.isLetter || $0.isNumber }) else { return }
                self.offer(in: tv, range: r)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }

        func offer(in tv: FixTextView, range: NSRange) {
            popover?.close()
            let heard = (tv.string as NSString).substring(with: range)
            let p = NSPopover()
            p.behavior = .transient
            p.animates = false
            p.appearance = NSAppearance(named: StickyNoteController.onLight ? .aqua : .darkAqua)
            let box = SpeechFixBox(heard: heard, close: { [weak p] in p?.close() }) { [weak self] right in
                self?.parent.onCorrect(range, right) ?? ""
            }
            p.contentViewController = NSHostingController(rootView: box)
            popover = p
            guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            rect.origin.x += tv.textContainerOrigin.x
            rect.origin.y += tv.textContainerOrigin.y
            p.show(relativeTo: rect, of: tv, preferredEdge: .minY)
        }
    }
}

final class FixTextView: NSTextView {
    weak var coordinator: CorrectableText.Coordinator?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if selectedRange().length > 0 {
            let item = NSMenuItem(title: "Correct what I said\u{2026}", action: #selector(correctSelection), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        return menu
    }

    @objc private func correctSelection() { coordinator?.offer(in: self, range: selectedRange()) }
}

/// The box beside the selection: what was heard, ready to be typed over.
struct SpeechFixBox: View {
    let heard: String
    let close: () -> Void
    let apply: (String) -> String
    @State private var right: String
    @State private var said: String?
    @FocusState private var focused: Bool
    @ObservedObject private var look = HubLook.shared

    init(heard: String, close: @escaping () -> Void, apply: @escaping (String) -> String) {
        self.heard = heard
        self.close = close
        self.apply = apply
        _right = State(initialValue: heard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            Text("What did you say?").font(.hub(size: HubLook.Size.label, weight: HubLook.Weight.title)).foregroundStyle(look.soft)
            if let said {
                Text(said).font(.hub(size: HubLook.Size.secondary)).foregroundStyle(look.ink).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: HubLook.Space.s) {
                    TextField("", text: $right)
                        .textFieldStyle(.plain)
                        .font(.hub(size: HubLook.Size.body))
                        .padding(.horizontal, HubLook.Space.s).frame(height: HubLook.field)
                        .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.Corner.medium))
                        .focused($focused)
                        .onSubmit(fix)
                        .frame(minWidth: 220)
                    Button("Correct", action: fix)
                        .buttonStyle(.plain)
                        .font(.hub(size: HubLook.Size.secondary, weight: HubLook.Weight.control))
                        .foregroundStyle(look.onButton)
                        .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                        .background(look.buttonFill, in: RoundedRectangle(cornerRadius: HubLook.pill))
                        .disabled(trimmed.isEmpty || trimmed == heard)
                }
                Text("Fixes this message and teaches dictation for next time.")
                    .font(.hub(size: HubLook.Size.label)).foregroundStyle(look.soft)
            }
        }
        .padding(HubLook.Space.m)
        .background(look.ground)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onExitCommand(perform: close)
    }

    private var trimmed: String { right.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func fix() {
        guard !trimmed.isEmpty, trimmed != heard else { close(); return }
        said = apply(trimmed)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { close() }
    }
}
