// The Journal tab in Point's window: write, and Save adds it to today's daily note in the
// Obsidian vault (Journal.swift), under a "## HH:mm" heading. Laid out like the phone page's
// Journal: a slim row on top (the day and the word count; Entries, Preview, Save), then the
// text straight on the window, no box. Markdown keys as in Obsidian: ⌘B ⌘I ⌘⇧X ⌘⇧H ⌘1–3 ⌘L ⌘K;
// Return carries a list on. The draft is kept until it is saved.

import AppKit
import SwiftUI

final class JournalModel: ObservableObject {
    static let shared = JournalModel()
    private static let draftKey = "journalDraft"

    @Published private(set) var text = UserDefaults.standard.string(forKey: JournalModel.draftKey) ?? ""
    @Published var preview = false
    @Published var entriesOpen = false
    @Published private(set) var said: String?
    /// The day shown under Entries, as Journal.state gives it.
    @Published private(set) var day: [String: Any] = [:]
    /// Note names for a [[link]] being typed.
    @Published private(set) var suggestions: [String] = []
    weak var editor: JournalTextView?

    private var names: [String] = []
    private var namesAt = Date.distantPast

    /// A saved day being edited: its date and the note as it was when editing began.
    struct Editing { let date: String; let original: String }
    @Published private(set) var editing: Editing?

    var words: Int { text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count }

    func changed(_ s: String) {
        text = s
        // An edit of a saved day is not a draft: kept as one, it would come back as a new entry.
        if editing == nil { UserDefaults.standard.set(s, forKey: Self.draftKey) }
    }

    /// Saved entries stay editable: the shown day's whole note comes into the editor, and Save
    /// writes it back in place of the note.
    func editDay() {
        guard day["on"] as? Bool == true, let date = day["date"] as? String else { return }
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            flash("Save or clear what you\u{2019}re writing first"); return
        }
        let original = day["text"] as? String ?? ""
        editing = Editing(date: date, original: original)
        editor?.string = original
        changed(original)
        entriesOpen = false
        preview = false
    }

    func cancelEdit() {
        editing = nil
        editor?.clear()
        changed("")
    }

    func save() {
        if let e = editing {
            let r = Journal.replace(text, dateString: e.date, expected: e.original)
            guard r.ok else { flash(r.said); return }
            editing = nil
            editor?.clear()
            changed("")
            preview = false
            day = r.state
            entriesOpen = true
            flash(r.said)
            return
        }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { flash("Write something first"); return }
        let r = Journal.append(t, dateString: nil)
        guard r.ok else { flash(r.said); return }
        editor?.clear()
        changed("")
        suggestions = []
        preview = false
        day = r.state
        flash(r.said)
    }

    /// The day's note, read off the main thread. nil: today.
    func load(_ date: String? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let s = Journal.state(date)
            DispatchQueue.main.async { self.day = s }
        }
    }

    func flash(_ s: String) {
        said = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.said == s { self?.said = nil } }
    }

    /// Called as the text changes: what is typed after an open [[ picks the names to offer.
    func suggest(_ partial: String?) {
        guard let partial else { if !suggestions.isEmpty { suggestions = [] }; return }
        if Date().timeIntervalSince(namesAt) > 60 {
            namesAt = Date()
            DispatchQueue.global(qos: .userInitiated).async {
                let all = Journal.names()
                DispatchQueue.main.async { self.names = all; self.editor?.checkLink() }
            }
        }
        let q = partial.lowercased()
        let starts = names.filter { $0.lowercased().hasPrefix(q) }
        let has = q.isEmpty ? [] : names.filter { !$0.lowercased().hasPrefix(q) && $0.lowercased().contains(q) }
        suggestions = Array((starts + has).prefix(10))
    }
}

// ─── The editor ──────────────────────────────────────────────────────────────

final class JournalTextView: NSTextView {
    private var ns: NSString { string as NSString }

    func clear() {
        string = ""
        undoManager?.removeAllActions()
    }

    /// One change, undoable, with the selection after it.
    private func replace(_ r: NSRange, with s: String, select: NSRange) {
        guard shouldChangeText(in: r, replacementString: s) else { return }
        textStorage?.replaceCharacters(in: r, with: NSAttributedString(string: s, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(select)
        scrollRangeToVisible(select)
    }

    private func wrap(_ a: String, _ b: String) {
        let r = selectedRange(), s = ns
        let la = (a as NSString).length, lb = (b as NSString).length
        let sel = s.substring(with: r)
        if r.location >= la, NSMaxRange(r) + lb <= s.length,
           s.substring(with: NSRange(location: r.location - la, length: la)) == a,
           s.substring(with: NSRange(location: NSMaxRange(r), length: lb)) == b {
            replace(NSRange(location: r.location - la, length: r.length + la + lb), with: sel,
                    select: NSRange(location: r.location - la, length: r.length))
            return
        }
        replace(r, with: a + sel + b, select: NSRange(location: r.location + la, length: r.length))
    }

    /// The whole lines the selection touches, without the last line's newline.
    private func lines() -> NSRange {
        var r = ns.lineRange(for: selectedRange())
        if r.length > 0, ns.character(at: NSMaxRange(r) - 1) == 10 { r.length -= 1 }
        return r
    }

    private static let listPrefix = try! NSRegularExpression(pattern: #"^(\s*)(- \[[ xX]\] |[-*+] |\d+[.)] |> )?"#)

    /// Bullet, numbered, checkbox or quote on the selected lines; off again if they all have it.
    private func prefix(_ kind: String) {
        let r = lines(), old = ns.substring(with: r), c = selectedRange()
        let rows = old.components(separatedBy: "\n")
        func parts(_ l: String) -> (indent: String, mark: String, body: String) {
            let ln = l as NSString
            guard let m = Self.listPrefix.firstMatch(in: l, range: NSRange(location: 0, length: ln.length)) else { return ("", "", l) }
            let mark = m.range(at: 2).location == NSNotFound ? "" : ln.substring(with: m.range(at: 2))
            return (ln.substring(with: m.range(at: 1)), mark, ln.substring(from: m.range.length))
        }
        let has = { (l: String) -> Bool in
            let p = parts(l).mark
            if kind == "1. " { return p.first?.isNumber == true }
            if kind == "- " { return ["- ", "* ", "+ "].contains(p) }
            return p == kind
        }
        let off = rows.allSatisfy(has)
        var n = 0
        let out = rows.map { l -> String in
            let p = parts(l)
            if off { return p.indent + p.body }
            n += 1
            return p.indent + (kind == "1. " ? "\(n). " : kind) + p.body
        }.joined(separator: "\n")
        let delta = (out as NSString).length - (old as NSString).length
        let select = rows.count == 1 ? NSRange(location: max(r.location, c.location + delta), length: 0)
                                     : NSRange(location: r.location, length: (out as NSString).length)
        replace(r, with: out, select: select)
    }

    /// ⌘1–3: the line becomes that heading, or plain again if it already is.
    private func heading(_ level: Int) {
        let r = lines(), c = selectedRange()
        let first = ns.lineRange(for: NSRange(location: r.location, length: 0))
        var lineR = first
        if lineR.length > 0, ns.character(at: NSMaxRange(lineR) - 1) == 10 { lineR.length -= 1 }
        let line = ns.substring(with: lineR)
        let body = line.replacingOccurrences(of: #"^#{1,6} "#, with: "", options: .regularExpression)
        let had = (line as NSString).length - (body as NSString).length - 1
        let new = had == level ? body : String(repeating: "#", count: level) + " " + body
        let delta = (new as NSString).length - (line as NSString).length
        replace(lineR, with: new, select: NSRange(location: max(lineR.location, c.location + delta), length: 0))
    }

    /// The window's keys for the journal (StickyPanel asks here first while this has the cursor).
    func handleKey(_ key: String, shift: Bool, code: UInt16) -> Bool {
        let model = JournalModel.shared
        if code == 36 || code == 76 { if !shift { model.save(); return true }; return false }
        switch (key, shift) {
        case ("s", false): model.save()
        case ("b", false): wrap("**", "**")
        case ("i", false): wrap("*", "*")
        case ("x", true): wrap("~~", "~~")
        case ("h", true): wrap("==", "==")
        case ("1", false): heading(1)
        case ("2", false): heading(2)
        case ("3", false): heading(3)
        case ("l", false): prefix("- [ ] ")
        case ("k", false): wrap("[[", "]]")
        case ("p", true): model.preview.toggle()
        default: return false
        }
        return true
    }

    // Return on a list, task, numbered or quote line carries it on; on an empty one it ends it.
    private static let carry = try! NSRegularExpression(pattern: #"^(\s*)(- \[[ xX]\] |[-*+] |(\d+)([.)]) |> ?)"#)

    override func insertNewline(_ sender: Any?) {
        let c = selectedRange()
        guard c.length == 0 else { super.insertNewline(sender); return }
        let lineStart = ns.lineRange(for: NSRange(location: c.location, length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: c.location - lineStart))
        guard let m = Self.carry.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) else {
            super.insertNewline(sender); return
        }
        let b = before as NSString
        let indent = b.substring(with: m.range(at: 1))
        var lineEnd = ns.lineRange(for: NSRange(location: c.location, length: 0))
        if lineEnd.length > 0, ns.character(at: NSMaxRange(lineEnd) - 1) == 10 { lineEnd.length -= 1 }
        let rest = ns.substring(with: NSRange(location: lineStart + m.range.length, length: NSMaxRange(lineEnd) - lineStart - m.range.length))
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            replace(NSRange(location: lineStart, length: NSMaxRange(lineEnd) - lineStart), with: indent,
                    select: NSRange(location: lineStart + (indent as NSString).length, length: 0))
            return
        }
        var mark = b.substring(with: m.range(at: 2))
        if m.range(at: 3).location != NSNotFound, let n = Int(b.substring(with: m.range(at: 3))) {
            mark = "\(n + 1)" + b.substring(with: m.range(at: 4)) + " "
        } else if mark.contains("[x]") || mark.contains("[X]") {
            mark = "- [ ] "
        }
        let add = "\n" + indent + mark
        replace(c, with: add, select: NSRange(location: c.location + (add as NSString).length, length: 0))
    }

    /// Tab takes the first name offered for a [[link]].
    override func insertTab(_ sender: Any?) {
        if let first = JournalModel.shared.suggestions.first { pick(first) } else { super.insertTab(sender) }
    }

    private static let openLink = try! NSRegularExpression(pattern: #"\[\[([^\]\[\n|]*)$"#)

    private func linkTyped() -> String? {
        let c = selectedRange()
        guard c.length == 0 else { return nil }
        let from = max(0, c.location - 120)
        let before = ns.substring(with: NSRange(location: from, length: c.location - from))
        guard let m = Self.openLink.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) else { return nil }
        return (before as NSString).substring(with: m.range(at: 1))
    }

    func checkLink() { JournalModel.shared.suggest(linkTyped()) }

    /// A name picked for the [[link]] being typed: it goes in with the closing brackets.
    func pick(_ name: String) {
        guard let partial = linkTyped() else { return }
        let c = selectedRange(), start = c.location - (partial as NSString).length
        let closes = c.location + 2 <= ns.length && ns.substring(with: NSRange(location: c.location, length: 2)) == "]]"
        let r = NSRange(location: start, length: c.location - start + (closes ? 2 : 0))
        replace(r, with: name + "]]", select: NSRange(location: start + (name as NSString).length + 2, length: 0))
        window?.makeFirstResponder(self)
    }

    override func didChangeText() {
        super.didChangeText()
        JournalModel.shared.changed(string)
        checkLink()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting { checkLink() }
    }
}

struct JournalEditor: NSViewRepresentable {
    @ObservedObject var look = HubLook.shared
    var scale: Double

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let tv = JournalTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = true
        tv.textContainerInset = NSSize(width: HubLook.margin - 5, height: 6)
        tv.setAccessibilityLabel("Journal entry")
        style(tv)
        tv.string = JournalModel.shared.text
        scroll.documentView = tv
        JournalModel.shared.editor = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let tv = scroll.documentView as? JournalTextView { style(tv) }
    }

    private func style(_ tv: JournalTextView) {
        let font = StickyNoteController.font(15 * CGFloat(scale))
        let para = NSMutableParagraphStyle()
        para.lineSpacing = HubLook.leading(HubLook.Size.body * CGFloat(scale))
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: StickyNoteController.ink, .paragraphStyle: para]
        tv.typingAttributes = attrs
        if let ts = tv.textStorage, ts.length > 0 { ts.setAttributes(attrs, range: NSRange(location: 0, length: ts.length)) }
        tv.font = font
        tv.textColor = StickyNoteController.ink
        tv.insertionPointColor = StickyNoteController.accent
        tv.selectedTextAttributes = [.backgroundColor: StickyNoteController.accent.withAlphaComponent(0.35)]
    }
}

// ─── Reading: a small Markdown renderer ──────────────────────────────────────

enum JournalMarkdown {
    enum Block: Hashable {
        case heading(Int, String), bullet(Int, String), task(Int, Bool, String), numbered(Int, String, String)
        case quote(String), code(String), rule, para(String), gap
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = [], lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n"), i = 0
        // Properties at the top are not shown, as in Obsidian's reading view.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeSubrange(0...end) }
        func match(_ p: String, _ s: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
            return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (s as NSString).substring(with: m.range(at: $0)) }
        }
        while i < lines.count {
            let l = lines[i]
            if l.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                out.append(.code(code.joined(separator: "\n")))
            } else if let m = match(#"^(#{1,6}) (.*)$"#, l) {
                out.append(.heading(m[1].count, m[2]))
            } else if let m = match(#"^(\s*)[-*+] \[([ xX])\] (.*)$"#, l) {
                out.append(.task(m[1].count / 2, m[2] != " ", m[3]))
            } else if let m = match(#"^(\s*)[-*+] (.*)$"#, l) {
                out.append(.bullet(m[1].count / 2, m[2]))
            } else if let m = match(#"^(\s*)(\d+[.)]) (.*)$"#, l) {
                out.append(.numbered(m[1].count / 2, m[2], m[3]))
            } else if let m = match(#"^>\s?(.*)$"#, l) {
                out.append(.quote(m[1]))
            } else if match(#"^\s*([-*_])(\s*\1){2,}\s*$"#, l) != nil {
                out.append(.rule)
            } else if l.trimmingCharacters(in: .whitespaces).isEmpty {
                if out.last != .gap { out.append(.gap) }
            } else {
                out.append(.para(l))
            }
            i += 1
        }
        return out
    }

    private static let special = try! NSRegularExpression(pattern: #"!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]|==(.+?)==|(?:^|(?<=\s))#[\p{L}\p{N}_/-]*[\p{L}_/-][\p{L}\p{N}_/-]*"#)

    /// One line's words: Markdown's own inline marks, plus [[links]], ==highlights== and #tags.
    static func inline(_ s: String, accent: Color) -> AttributedString {
        let ns = s as NSString
        var out = AttributedString(), at = 0
        func plain(_ t: String) -> AttributedString {
            (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
        }
        for m in special.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > at { out += plain(ns.substring(with: NSRange(location: at, length: m.range.location - at))) }
            var piece: AttributedString
            if m.range(at: 1).location != NSNotFound {
                piece = AttributedString(ns.substring(with: m.range(at: m.range(at: 2).location != NSNotFound ? 2 : 1)))
                piece.foregroundColor = accent
            } else if m.range(at: 3).location != NSNotFound {
                piece = plain(ns.substring(with: m.range(at: 3)))
                piece.backgroundColor = accent.opacity(0.35)
            } else {
                piece = AttributedString(ns.substring(with: m.range))
                piece.foregroundColor = accent
            }
            out += piece
            at = NSMaxRange(m.range)
        }
        if at < ns.length { out += plain(ns.substring(from: at)) }
        return out
    }
}

struct JournalRendered: View {
    let text: String
    var scale: Double
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        let z = CGFloat(scale)
        VStack(alignment: .leading, spacing: HubLook.Space.s * z) {
            ForEach(Array(JournalMarkdown.blocks(text).enumerated()), id: \.offset) { _, b in
                block(b, z)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func line(_ s: String, _ z: CGFloat) -> Text {
        Text(JournalMarkdown.inline(s, accent: look.accent))
    }

    @ViewBuilder private func block(_ b: JournalMarkdown.Block, _ z: CGFloat) -> some View {
        let body = Font.hub(size: HubLook.Size.body * z, design: look.design)
        switch b {
        case .heading(let n, let s):
            line(s, z).font(.hub(size: [22, 19, 17, 15, 15, 15][min(n, 6) - 1] * z, weight: .semibold, design: look.design))
                .foregroundStyle(look.ink).padding(.top, HubLook.Space.s * z)
        case .bullet(let d, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(look.soft); line(s, z) }
                .font(body).foregroundStyle(look.ink).padding(.leading, CGFloat(d) * HubLook.Space.l)
        case .task(let d, let done, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? look.soft : look.ink)
                line(s, z).strikethrough(done).foregroundStyle(done ? look.soft : look.ink)
            }.font(body).padding(.leading, CGFloat(d) * HubLook.Space.l)
        case .numbered(let d, let n, let s):
            HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) { Text(n).foregroundStyle(look.soft).monospacedDigit(); line(s, z) }
                .font(body).foregroundStyle(look.ink).padding(.leading, CGFloat(d) * HubLook.Space.l)
        case .quote(let s):
            line(s, z).font(body).foregroundStyle(look.soft).padding(.leading, HubLook.Space.m)
                .overlay(alignment: .leading) { Rectangle().fill(look.accent).frame(width: 3) }
        case .code(let s):
            Text(s).font(.hub(size: HubLook.Size.secondary * z, design: .monospaced)).foregroundStyle(look.ink)
                .padding(HubLook.Space.m).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: HubLook.Corner.large).fill(look.fill))
        case .rule:
            Rectangle().fill(look.line).frame(height: 1).padding(.vertical, HubLook.Space.s)
        case .para(let s):
            line(s, z).font(body).foregroundStyle(look.ink).fixedSize(horizontal: false, vertical: true)
        case .gap:
            Color.clear.frame(height: 2)
        }
    }
}

// ─── The tab ─────────────────────────────────────────────────────────────────

struct JournalView: View {
    @ObservedObject private var model = JournalModel.shared
    @ObservedObject private var look = HubLook.shared
    @AppStorage(Ask.textScaleKey) private var scale = 1.0

    private var today: String {
        let f = DateFormatter(); f.dateFormat = "EEEE, d MMM"
        return f.string(from: Date())
    }

    var body: some View {
        let z = CGFloat(scale)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HubLook.Space.xs) {
                Text(model.said ?? (model.editing.map { "Editing \(JournalView.dayTitle($0.date))" }
                                    ?? (model.words > 0 ? "\(today) \u{00B7} \(model.words) \(model.words == 1 ? "word" : "words")" : today)))
                    .font(.hub(size: HubLook.Size.secondary * z, design: look.design))
                    .foregroundStyle(model.said == nil ? look.soft : look.accent)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                icon("calendar", on: model.entriesOpen, help: "This day\u{2019}s note in Obsidian") {
                    model.entriesOpen.toggle()
                    if model.entriesOpen { model.load(model.day["date"] as? String) }
                }
                icon("eye", on: model.preview, help: "Preview (\u{2318}\u{21E7}P)") { model.preview.toggle() }
                if model.editing != nil {
                    Button { model.cancelEdit() } label: {
                        Text("Cancel").font(.hub(size: HubLook.Size.secondary * z, weight: HubLook.Weight.control, design: look.design)).foregroundStyle(look.soft)
                            .padding(.leading, HubLook.Space.s).frame(height: HubLook.control)
                    }
                    .buttonStyle(.plain).help("Leave the note as it was")
                }
                Button { model.save() } label: {
                    Text(model.editing == nil ? "Save" : "Save changes").font(.hub(size: HubLook.Size.secondary * z, weight: HubLook.Weight.control, design: look.design)).foregroundStyle(look.accent)
                        .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                }
                .buttonStyle(.plain).help("Add this to today\u{2019}s note in Obsidian (\u{2318}S)")
            }
            .padding(.leading, HubLook.margin).padding(.trailing, HubLook.margin - HubLook.Space.s).padding(.bottom, HubLook.Space.xs)

            if !model.suggestions.isEmpty && !model.preview && !model.entriesOpen {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: HubLook.Space.s) {
                        ForEach(model.suggestions, id: \.self) { n in
                            Button { model.editor?.pick(n) } label: {
                                Text(n).font(.hub(size: HubLook.Size.secondary * z, weight: HubLook.Weight.control, design: look.design)).foregroundStyle(look.accent)
                                    .lineLimit(1).padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.Space.xs)
                                    .background(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous).fill(look.accent.opacity(0.16)))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, HubLook.margin)
                }
                .padding(.bottom, HubLook.Space.xs)
                .help("Tab picks the first")
            }

            ZStack(alignment: .topLeading) {
                JournalEditor(scale: scale)
                    .opacity(model.preview || model.entriesOpen ? 0 : 1)
                    .allowsHitTesting(!model.preview && !model.entriesOpen)
                if model.entriesOpen {
                    entries(z)
                } else if model.preview {
                    ScrollView {
                        if model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Nothing written yet.").font(.hub(size: HubLook.Size.body * z, design: look.design)).foregroundStyle(look.soft)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.s)
                        } else {
                            JournalRendered(text: model.text, scale: scale).padding(.horizontal, HubLook.margin).padding(.vertical, HubLook.Space.s)
                        }
                    }
                }
            }
        }
        .padding(.top, HubLook.Space.xs)
    }

    private func icon(_ name: String, on: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: on ? name + (name == "calendar" ? "" : ".fill") : name)
                .font(.hub(size: HubLook.Size.body * CGFloat(scale), weight: on ? HubLook.Weight.title : HubLook.Weight.body))
                .foregroundStyle(on ? look.accent : look.soft)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    /// The day's note as Obsidian has it, a day at a time.
    private func entries(_ z: CGFloat) -> some View {
        let d = model.day
        let date = d["date"] as? String ?? ""
        let todayKey: String = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }()
        let title = Self.dayTitle(date)
        let prev = d["prev"] as? String
        let next = (d["next"] as? String) ?? (date != todayKey && !date.isEmpty ? todayKey : nil)
        let text = d["text"] as? String ?? ""
        let file = (d["path"] as? String ?? "").components(separatedBy: "/").last ?? ""
        return VStack(spacing: 4) {
            HStack {
                arrow("chevron.left", prev)
                Spacer()
                VStack(spacing: 2) {
                    Text(title).font(.hub(size: HubLook.Size.body * z, weight: HubLook.Weight.title, design: look.design)).foregroundStyle(look.ink)
                    Text(file).font(.hub(size: HubLook.Size.label * z, design: look.design)).foregroundStyle(look.soft)
                }
                Spacer()
                arrow("chevron.right", next)
                if d["on"] as? Bool == true {
                    Button { model.editDay() } label: {
                        Image(systemName: "pencil").font(.hub(size: HubLook.icon * CGFloat(scale), weight: HubLook.Weight.control))
                            .foregroundStyle(look.accent).frame(width: 30, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Edit this day\u{2019}s note")
                }
            }
            .padding(.horizontal, HubLook.margin - HubLook.Space.s)
            ScrollView {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(d["on"] as? Bool == false ? "No Obsidian vault found." : "No entries yet.")
                        .font(.hub(size: HubLook.Size.body * z, design: look.design)).foregroundStyle(look.soft)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.s)
                } else {
                    JournalRendered(text: text, scale: scale).padding(.horizontal, HubLook.margin).padding(.vertical, HubLook.Space.s)
                }
            }
        }
    }

    /// "Today", or "Tue 16 Dec 2026", for a yyyy-MM-dd date.
    static func dayTitle(_ date: String) -> String {
        let p = DateFormatter(); p.dateFormat = "yyyy-MM-dd"
        if date == p.string(from: Date()) { return "Today" }
        guard let day = p.date(from: date) else { return date }
        let f = DateFormatter(); f.dateFormat = "EEE d MMM yyyy"
        return f.string(from: day)
    }

    private func arrow(_ symbol: String, _ to: String?) -> some View {
        Button { if let to { model.load(to) } } label: {
            Image(systemName: symbol).font(.hub(size: HubLook.icon * CGFloat(scale), weight: HubLook.Weight.control))
                .foregroundStyle(to == nil ? look.faint : look.accent).frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(to == nil)
    }
}
