// The Geeta tab: one verse at a time, chosen for the day, in English. Pointing at it shows the
// Sanskrit and its transliteration; under it, a short commentary meant to make the reader think.
// The book itself is for reading the whole thing; this tab is for sitting with one verse.
// It shows only when `gita.md` is in Point's folder: that file is the reader's notes, and a
// "Teacher:" line at its top says whose teaching the commentary should follow.
//
// The verses come from gita.json in the app's Resources: the Sanskrit and its transliteration
// (from the Unlicense gita/gita data) and a public-domain English translation.

import SwiftUI

enum Gita {
    struct Verse: Decodable, Hashable {
        let n: Int
        let sa: String
        let tr: String
        let en: String
    }
    struct Chapter: Decodable {
        let n: Int
        let sanskrit: String
        let name: String
        let english: String
        let verses: [Verse]
    }
    private struct Book: Decodable {
        let translation: String
        let chapters: [Chapter]
    }

    static var notesFile: URL { POINT_DIR.appendingPathComponent("gita.md") }
    /// The tab is there when the notes file is.
    static var on: Bool { FileManager.default.fileExists(atPath: notesFile.path) }

    private static let book: Book? = {
        let candidates = [Bundle.main.url(forResource: "gita", withExtension: "json"),
                          POINT_DIR.appendingPathComponent("gita.json")].compactMap { $0 }
        for url in candidates {
            if let data = try? Data(contentsOf: url), let book = try? JSONDecoder().decode(Book.self, from: data) { return book }
        }
        return nil
    }()
    static var chapters: [Chapter] { book?.chapters ?? [] }
    static var translation: String { book?.translation ?? "" }
    static func chapter(_ n: Int) -> Chapter? { chapters.first { $0.n == n } }

    /// The English without the speaker's opening ("The Blessed Lord said: …").
    static func english(_ v: Verse) -> String {
        guard let r = v.en.range(of: #"^[A-Z][^:.]{2,40} said: "#, options: .regularExpression) else { return v.en }
        return String(v.en[r.upperBound...])
    }

    // ─── Today's verse ─────────────────────────────────────────────────────────
    // The verses worth a day on their own: the ones people carry with them, not the lists of
    // warriors or the catalogue of glories.

    private static let worthADay: [(Int, Int)] = [
        (2, 11), (2, 13), (2, 14), (2, 20), (2, 22), (2, 23), (2, 27), (2, 38), (2, 40), (2, 47), (2, 48), (2, 50),
        (2, 55), (2, 56), (2, 62), (2, 63), (2, 64), (2, 69), (2, 70), (2, 71), (3, 8), (3, 19), (3, 21), (3, 27),
        (3, 30), (3, 35), (3, 37), (3, 42), (4, 7), (4, 8), (4, 18), (4, 20), (4, 22), (4, 34), (4, 38), (4, 39),
        (4, 42), (5, 10), (5, 18), (5, 21), (5, 22), (6, 5), (6, 6), (6, 17), (6, 19), (6, 26), (6, 35), (6, 40),
        (7, 3), (7, 7), (7, 19), (8, 6), (8, 7), (9, 22), (9, 26), (9, 27), (9, 29), (10, 20), (10, 41), (11, 32),
        (11, 33), (12, 13), (12, 14), (12, 15), (12, 18), (12, 19), (14, 24), (15, 7), (15, 15), (16, 1), (16, 21),
        (17, 3), (17, 15), (17, 20), (18, 45), (18, 47), (18, 48), (18, 58), (18, 61), (18, 63), (18, 66), (18, 78),
    ]
    private static var pool: [(Int, Int)] {
        worthADay.filter { c, v in chapter(c)?.verses.contains { $0.n == v && !$0.en.isEmpty } == true }
    }

    /// Today's pick, kept as "2026-12-18|2.47" so the Mac and the phone show the same verse and
    /// "Another verse" holds until midnight.
    static let todayKey = "gitaToday"
    static let chapterKey = "gitaChapter"
    static let verseKey = "gitaVerse"

    private static var dayStamp: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// The verse for today: the one picked today, else the day's own from the list.
    static func today() -> (Chapter, Verse)? {
        let saved = (UserDefaults.standard.string(forKey: todayKey) ?? "").split(separator: "|")
        if saved.count == 2, saved[0] == dayStamp, let hit = lookup(String(saved[1])) { return hit }
        let list = pool
        guard !list.isEmpty else { return nil }
        // A stride that visits every verse in the list before repeating one.
        let day = Int(Date().timeIntervalSince1970 / 86_400)
        let stride = [37, 41, 43, 47, 53, 59].first { gcd($0, list.count) == 1 } ?? 1
        let (c, v) = list[(day * stride) % list.count]
        return set("\(c).\(v)")
    }

    /// Another verse from the list for the rest of today.
    @discardableResult static func another() -> (Chapter, Verse)? {
        let now = today().map { "\($0.0.n).\($0.1.n)" }
        let others: [String] = pool.map { "\($0.0).\($0.1)" }.filter { $0 != now }
        guard let key = others.randomElement() else { return today() }
        return set(key)
    }

    @discardableResult private static func set(_ key: String) -> (Chapter, Verse)? {
        guard let hit = lookup(key) else { return nil }
        let d = UserDefaults.standard
        let stamp = dayStamp + "|" + key
        if d.string(forKey: todayKey) != stamp { d.set(stamp, forKey: todayKey) }
        // For Ask: the verse open in the tab.
        if d.integer(forKey: chapterKey) != hit.0.n { d.set(hit.0.n, forKey: chapterKey) }
        if d.integer(forKey: verseKey) != hit.1.n { d.set(hit.1.n, forKey: verseKey) }
        return hit
    }

    private static func lookup(_ key: String) -> (Chapter, Verse)? {
        let p = key.split(separator: ".").compactMap { Int($0) }
        guard p.count == 2, let ch = chapter(p[0]), let v = ch.verses.first(where: { $0.n == p[1] }) else { return nil }
        return (ch, v)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    static var chapterNow: Int {
        let n = UserDefaults.standard.integer(forKey: chapterKey)
        return (1...18).contains(n) ? n : 1
    }
    static var verseNow: Int? {
        let n = UserDefaults.standard.integer(forKey: verseKey)
        return n > 0 ? n : nil
    }

    /// Whether the tab is in front, for Ask: set on the main thread, read by the prompt.
    static var inView = false
    /// A question just came from the phone's Geeta tab: for a short while the prompt reads as
    /// if the tab were in front, so the answer is about the verse open there.
    static var phoneAskUntil = Date.distantPast


    // ─── Notes ─────────────────────────────────────────────────────────────────
    // gita.md: a "Teacher: …" line, then a "## 6.5" heading per verse with the note under it.

    static func readNotes() -> String { (try? String(contentsOf: notesFile, encoding: .utf8)) ?? "" }

    static var teacher: String? {
        for line in readNotes().components(separatedBy: "\n").prefix(10) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix("teacher:") {
                let name = t.dropFirst("teacher:".count).trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : name
            }
        }
        return nil
    }

    /// Every note, by "6.5".
    static func notes(in text: String = readNotes()) -> [String: String] {
        var out: [String: String] = [:]
        var key: String?
        var body: [String] = []
        func close() {
            if let key {
                let note = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !note.isEmpty { out[key] = note }
            }
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                close()
                key = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                body = []
            } else if key != nil {
                body.append(line)
            }
        }
        close()
        return out
    }

    /// Writes one verse's note (empty removes it), keeping the rest of the file as it was and
    /// the verses in order.
    static func setNote(_ key: String, _ note: String) {
        let text = readNotes()
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        // Take out the verse's old section.
        if let start = lines.firstIndex(where: { $0.hasPrefix("## ") && $0.dropFirst(3).trimmingCharacters(in: .whitespaces) == key }) {
            var end = start + 1
            while end < lines.count, !lines[end].hasPrefix("## ") { end += 1 }
            lines.removeSubrange(start..<end)
        }
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            // Before the first verse that comes after it.
            let at = lines.firstIndex { line in
                guard line.hasPrefix("## "), let other = order(line.dropFirst(3).trimmingCharacters(in: .whitespaces)),
                      let mine = order(key) else { return false }
                return other > mine
            } ?? lines.count
            while at == lines.count, let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
            let section = ["## \(key)", clean, ""]
            let insertAt = min(at, lines.count)
            if insertAt > 0, !(lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty) {
                lines.insert(contentsOf: [""] + section, at: insertAt)
            } else {
                lines.insert(contentsOf: section, at: insertAt)
            }
        }
        var out = lines.joined(separator: "\n")
        if !out.hasSuffix("\n") { out += "\n" }
        try? out.write(to: notesFile, atomically: true, encoding: .utf8)
    }

    private static func order(_ key: String) -> Int? {
        let parts = key.split(separator: ".").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 1000 + parts[1] : nil
    }

    // ─── Commentary ────────────────────────────────────────────────────────────
    // Written by Claude the first time a verse is shown, in the way of the teacher on gita.md's
    // Teacher: line, and kept in gita-commentary.json by "6.5", teacher and style, so a new
    // teacher gets new commentary. The style is "short" (50 to 100 words, to make you think);
    // the longer ones the old reader wrote stay in the file, unused.

    static var commentaryFile: URL { POINT_DIR.appendingPathComponent("gita-commentary.json") }
    private static let style = "short"
    private static func commentaryKey(_ key: String) -> String { key + "|" + (teacher ?? "") + "|" + style }

    static func readCommentary() -> [String: String] {
        guard let data = try? Data(contentsOf: commentaryFile),
              let all = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        let t = "|" + (teacher ?? "") + "|" + style
        var out: [String: String] = [:]
        for (k, v) in all where k.hasSuffix(t) { out[String(k.dropLast(t.count))] = v }
        return out
    }

    private static var writing: Set<String> = []   // main thread only

    /// Writes the commentary for one verse if there is none yet, and calls back on the main
    /// thread with it (nil: it couldn't be written). Two asks for one verse make one request.
    static func writeCommentary(_ ch: Chapter, _ v: Verse, done: @escaping (String?) -> Void) {
        let key = "\(ch.n).\(v.n)"
        if let have = readCommentary()[key] { done(have); return }
        guard !writing.contains(key) else { return }
        writing.insert(key)
        let prompt = commentaryPrompt(ch, v)
        let cacheKey = commentaryKey(key)
        DispatchQueue.global(qos: .userInitiated).async {
            let text = Agents.quick(prompt, model: "sonnet", timeout: 120)?.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                writing.remove(key)
                if let text, !text.isEmpty {
                    var all = (try? Data(contentsOf: commentaryFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
                    all[cacheKey] = text
                    if let data = try? JSONEncoder().encode(all) { try? data.write(to: commentaryFile, options: .atomic) }
                }
                done(text?.isEmpty == false ? text : nil)
            }
        }
    }

    /// Forgets one verse's commentary, so the next showing writes it again.
    static func dropCommentary(_ key: String) {
        guard let data = try? Data(contentsOf: commentaryFile),
              var all = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        all[commentaryKey(key)] = nil
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: commentaryFile, options: .atomic) }
    }

    private static func commentaryPrompt(_ ch: Chapter, _ v: Verse) -> String {
        var p = "Write a short reflection on Bhagavad Gita \(ch.n).\(v.n) for someone who reads one verse a day.\n\n"
            + "Chapter \(ch.n), \(ch.name) (\(ch.english)).\n\(v.sa)\n\(v.tr)\n\(v.en)\n\n"
        if let teacher {
            p += "Read it the way \(teacher) taught it, in your own words; don't quote his books, and if you aren't sure "
                + "what he said about this verse, give the reading his tradition holds without putting words in his mouth.\n"
        }
        p += "Between 50 and 100 words, one paragraph. Don't retell the verse. Say the one thing in it that is easy to miss, "
            + "tie it to an ordinary working day, and end on a question that leaves the reader thinking, not an answer. "
            + "Plain, direct sentences. No headings, no lists, no markdown, no preamble, no stock phrases."
        return p
    }

    // ─── For Ask Point ─────────────────────────────────────────────────────────

    /// While the Geeta tab is in front: the verse of the day, the chapter around it and their
    /// notes, so a question typed there is about this. Empty otherwise.
    static func promptSection() -> String {
        guard inView || Date() < phoneAskUntil, let (ch, verse) = today() else { return "" }
        let teacher = teacher
        var p = "\nThey are sitting with one verse of the Bhagavad Gita in Point's Geeta tab: \(ch.n).\(verse.n), "
            + "from chapter \(ch.n), \(ch.name) (\(ch.english)). A question typed there is about this verse unless it says otherwise. "
        if let teacher {
            p += "They follow \(teacher)'s teaching: explain the way \(teacher) taught it, as far as you know it, and say so plainly when you aren't sure what \(teacher) said on a point. "
        }
        p += "Explain plainly, tie verses to each other and to their life when it helps, and don't quote long passages from any copyrighted commentary. "
            + "Cite verses as \(ch.n).5 and so on.\n"
        p += "The verse: \(ch.n).\(verse.n)\n\(verse.sa)\n\(verse.tr)\n\(verse.en)\n"
        if let c = readCommentary()["\(ch.n).\(verse.n)"] { p += "The commentary shown under it: \(c)\n" }
        let around = ch.verses.filter { abs($0.n - verse.n) <= 3 && $0.n != verse.n && !$0.en.isEmpty }
        if !around.isEmpty {
            p += "The verses around it (\(translation)):\n" + around.map { "\(ch.n).\($0.n) \($0.en)" }.joined(separator: "\n") + "\n"
        }
        let mine = notes().filter { $0.key.hasPrefix("\(ch.n).") }
            .sorted { (order($0.key) ?? 0) < (order($1.key) ?? 0) }
        if !mine.isEmpty {
            p += "Their own notes on this chapter:\n" + mine.map { "\($0.key): \($0.value)" }.joined(separator: "\n") + "\n"
        }
        return p
    }
}

// ─── The view ─────────────────────────────────────────────────────────────────

struct GitaView: View {
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    /// Today's pick: a change here (or from the phone) redraws the tab.
    @AppStorage(Gita.todayKey) private var todayRaw = ""
    @ObservedObject private var look = HubLook.shared
    /// The pointer is over the verse: the Sanskrit and transliteration show.
    @State private var hovering = false
    @State private var notes: [String: String] = Gita.notes()
    @State private var commentary: [String: String] = Gita.readCommentary()
    @State private var writing: Set<String> = []
    @State private var failed: Set<String> = []
    @State private var editing = false
    @State private var draft = ""
    /// Bumped when the window comes forward, so a new day picks a new verse.
    @State private var tick = 0
    @FocusState private var noteFocused: Bool

    private var k: CGFloat { CGFloat(scale) }

    var body: some View {
        let _ = (todayRaw, tick)
        Group {
            if let (ch, v) = Gita.today() {
                ScrollView(showsIndicators: false) {
                    page(ch, v)
                        .frame(maxWidth: 600 * k, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, HubLook.margin + HubLook.Space.s)
                        .padding(.top, HubLook.Space.xl).padding(.bottom, HubLook.Space.xxl)
                }
                .id("\(ch.n).\(v.n)")
                .onAppear { write(ch, v) }
            } else {
                Text("The Geeta's text is missing from this copy of Point.")
                    .font(.hub(size: HubLook.Size.body * k)).foregroundStyle(look.soft)
                    .padding(.horizontal, HubLook.margin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(look.ink)
        .tint(look.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // The file may have been edited elsewhere; the phone may have written a commentary.
            notes = Gita.notes()
            commentary = Gita.readCommentary()
            tick += 1
        }
    }

    @ViewBuilder private func page(_ ch: Gita.Chapter, _ v: Gita.Verse) -> some View {
        let key = "\(ch.n).\(v.n)"
        VStack(alignment: .leading, spacing: HubLook.Space.xl * k) {
            // 2.47 · The Yoga of Knowledge            Another verse
            HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
                Text(key).font(.hub(size: HubLook.Size.secondary * k, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(look.accent)
                Text(ch.english).font(.hub(size: HubLook.Size.secondary * k)).foregroundStyle(look.soft).lineLimit(1)
                Spacer(minLength: HubLook.Space.s)
                Button("Another verse") {
                    editing = false
                    hovering = false
                    if let (c2, v2) = Gita.another() { write(c2, v2) }
                }
                .buttonStyle(.plain)
                .font(.hub(size: HubLook.Size.secondary * k, weight: .medium)).foregroundStyle(look.soft)
                .help("Pick a different verse for today")
            }

            // The verse in English; pointing at it shows the Sanskrit and transliteration.
            VStack(alignment: .leading, spacing: HubLook.Space.l * k) {
                Text(Gita.english(v))
                    .font(.hubTitle(size: 26 * k, weight: .regular))
                    .lineSpacing(6 * k)
                    .fixedSize(horizontal: false, vertical: true)
                if hovering {
                    VStack(alignment: .leading, spacing: HubLook.Space.s * k) {
                        Text(v.sa).font(.system(size: 19 * k, design: .serif)).lineSpacing(4 * k)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(v.tr).font(.hubTitle(size: 16 * k, weight: .regular)).italic().lineSpacing(3 * k)
                            .foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, HubLook.Space.m)
                    .overlay(alignment: .leading) { Capsule().fill(look.accent.opacity(0.6)).frame(width: 2) }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.2)) { hovering = inside } }
            .help(hovering ? "" : "Point here for the Sanskrit")

            commentaryBlock(ch, v, key)
            noteBlock(key)
        }
        .textSelection(.enabled)
    }

    // ─── Commentary ──────────────────────────────────────────────────────────────

    private func write(_ ch: Gita.Chapter, _ v: Gita.Verse) {
        let key = "\(ch.n).\(v.n)"
        guard Ask.available, commentary[key] == nil, !writing.contains(key) else { return }
        writing.insert(key)
        failed.remove(key)
        Gita.writeCommentary(ch, v) { text in
            writing.remove(key)
            if let text { commentary[key] = text } else { failed.insert(key) }
        }
    }

    @ViewBuilder private func commentaryBlock(_ ch: Gita.Chapter, _ v: Gita.Verse, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s * k) {
            if let text = commentary[key] {
                Text(text).font(.hub(size: 16 * k)).lineSpacing(5 * k)
                    .foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                Button("Write again") {
                    Gita.dropCommentary(key)
                    commentary[key] = nil
                    write(ch, v)
                }
                .buttonStyle(.plain).font(.hub(size: HubLook.Size.label * k, weight: .medium)).foregroundStyle(look.faint)
            } else if !Ask.available {
                Text("Turn on Ask Point in Settings and Point writes a few lines on each verse here.")
                    .font(.hub(size: HubLook.Size.body * k)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            } else if failed.contains(key) {
                HStack(spacing: HubLook.Space.s) {
                    Text("Couldn’t write the commentary. Check you’re online, then try again.")
                        .font(.hub(size: HubLook.Size.body * k)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { write(ch, v) }
                        .buttonStyle(.plain).font(.hub(size: HubLook.Size.secondary * k, weight: .semibold)).foregroundStyle(look.accent)
                }
            } else {
                HStack(spacing: HubLook.Space.s) {
                    PulseDot(size: 7 * k)
                    Text("Writing a few lines on it…").font(.hub(size: HubLook.Size.body * k)).foregroundStyle(look.soft)
                }
                .onAppear { write(ch, v) }
            }
        }
        .padding(.top, HubLook.Space.l * k)
        .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    // ─── Their note ──────────────────────────────────────────────────────────────

    @ViewBuilder private func noteBlock(_ key: String) -> some View {
        if editing {
            VStack(alignment: .trailing, spacing: HubLook.Space.s) {
                TextField("Your note on \(key)", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.hub(size: HubLook.Size.body * k))
                    .lineLimit(2...8)
                    .focused($noteFocused)
                    .padding(HubLook.Space.s)
                    .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.Corner.medium))
                    .onExitCommand { editing = false }
                HStack(spacing: HubLook.Space.s) {
                    Button("Cancel") { editing = false }
                        .buttonStyle(.plain).foregroundStyle(look.soft)
                        .help("Close without saving (Esc)")
                    Button("Save") {
                        Gita.setNote(key, draft)
                        notes = Gita.notes()
                        editing = false
                    }
                    .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(look.onButton)
                    .padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.Space.xs)
                    .background(look.buttonFill, in: RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Save the note (\u{2318}\u{21A9})")
                }
                .font(.hub(size: HubLook.Size.secondary * k))
            }
        } else if let note = notes[key] {
            HStack(alignment: .top, spacing: HubLook.Space.s) {
                Capsule().fill(look.accent).frame(width: 2)
                Text(note).font(.hub(size: HubLook.Size.body * k)).italic().foregroundStyle(look.soft)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Edit") { draft = note; editing = true; noteFocused = true }
                    .buttonStyle(.plain).font(.hub(size: HubLook.Size.label * k, weight: .medium)).foregroundStyle(look.faint)
            }
        } else {
            Button("Add a note") { draft = ""; editing = true; noteFocused = true }
                .buttonStyle(.plain).font(.hub(size: HubLook.Size.secondary * k, weight: .medium)).foregroundStyle(look.faint)
        }
    }
}
