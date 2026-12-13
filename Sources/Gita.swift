// The Geeta tab: a chapter of the Bhagavad Gita at a time, verse under verse, with the reader's
// own notes. It shows only when `gita.md` is in Point's folder: that file is the notes, and a
// "Teacher:" line at its top says whose teaching the answers should follow.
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

    // ─── Where the reader is ───────────────────────────────────────────────────

    static let chapterKey = "gitaChapter"
    static let verseKey = "gitaVerse"
    /// The chapter open in the tab: the one they last read, else the first.
    static var chapterNow: Int {
        let n = UserDefaults.standard.integer(forKey: chapterKey)
        return (1...18).contains(n) ? n : 1
    }
    /// The verse they last clicked in that chapter, if any.
    static var verseNow: Int? {
        let n = UserDefaults.standard.integer(forKey: verseKey)
        return n > 0 ? n : nil
    }
    /// Whether the tab is in front, for Ask: set on the main thread, read by the prompt.
    static var inView = false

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
    // Written by Claude in Point's own words the first time a verse is opened, in the way of
    // the teacher on gita.md's Teacher: line, and kept in gita-commentary.json by "6.5" and
    // teacher, so a new teacher gets new commentary.

    static var commentaryFile: URL { POINT_DIR.appendingPathComponent("gita-commentary.json") }
    private static func commentaryKey(_ key: String) -> String { key + "|" + (teacher ?? "") }

    static func readCommentary() -> [String: String] {
        guard let data = try? Data(contentsOf: commentaryFile),
              let all = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        let t = "|" + (teacher ?? "")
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

    /// Forgets one verse's commentary, so the next opening writes it again.
    static func dropCommentary(_ key: String) {
        guard let data = try? Data(contentsOf: commentaryFile),
              var all = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        all[commentaryKey(key)] = nil
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: commentaryFile, options: .atomic) }
    }

    private static func commentaryPrompt(_ ch: Chapter, _ v: Verse) -> String {
        let around = ch.verses.filter { abs($0.n - v.n) <= 2 && $0.n != v.n && !$0.en.isEmpty }
            .map { "\(ch.n).\($0.n) \($0.en)" }.joined(separator: "\n")
        var p = "Write a short commentary on Bhagavad Gita \(ch.n).\(v.n), for someone studying the Gita verse by verse.\n\n"
            + "Chapter \(ch.n), \(ch.name) (\(ch.english)).\n\(v.sa)\n\(v.tr)\n\(v.en)\n\n"
            + (around.isEmpty ? "" : "The verses around it:\n\(around)\n\n")
        if let teacher {
            p += "Explain it the way \(teacher) taught it: his reading, his emphasis, his way of making it practical. "
                + "Write in your own words; don't quote his books. If you aren't sure what he said about this verse in particular, "
                + "give the reading his tradition holds and don't put words in his mouth.\n"
        }
        p += "About 150 to 220 words, in three short paragraphs and nothing else: first, what the verse says, glossing the two or three "
            + "Sanskrit words that carry it; then what it means; then what it asks of the reader in an ordinary day. "
            + "Plain prose, no headings, no lists, no markdown, no preamble."
        return p
    }

    // ─── For Ask Point ─────────────────────────────────────────────────────────

    /// While the Geeta tab is in front: the chapter they are reading, the verse they picked and
    /// their notes, so a question typed there is about this. Empty otherwise.
    static func promptSection() -> String {
        guard inView, let ch = chapter(chapterNow) else { return "" }
        let teacher = teacher
        var p = "\nThey are studying the Bhagavad Gita in Point's Geeta tab, chapter \(ch.n), \(ch.name) (\(ch.english)). "
            + "A question typed there is about this chapter unless it says otherwise. "
        if let teacher {
            p += "They follow \(teacher)'s teaching: explain the way \(teacher) taught it, as far as you know it, and say so plainly when you aren't sure what \(teacher) said on a point. "
        }
        p += "Explain plainly, tie verses to each other and to their life when it helps, and don't quote long passages from any copyrighted commentary. "
            + "Cite verses as \(ch.n).5 and so on.\n"
        if let v = verseNow, let verse = ch.verses.first(where: { $0.n == v }) {
            p += "The verse they have open: \(ch.n).\(v)\n\(verse.sa)\n\(verse.tr)\n\(verse.en)\n"
        }
        p += "The chapter in English (\(translation)):\n"
            + ch.verses.filter { !$0.en.isEmpty }.map { "\(ch.n).\($0.n) \($0.en)" }.joined(separator: "\n") + "\n"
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
    @AppStorage(Gita.chapterKey) private var chapterN = 1
    @AppStorage(Gita.verseKey) private var picked = 0
    @ObservedObject private var look = HubLook.shared
    @State private var notes: [String: String] = Gita.notes()
    @State private var commentary: [String: String] = Gita.readCommentary()
    @State private var writing: Set<String> = []
    @State private var failed: Set<String> = []
    @State private var editing: Int?
    @State private var draft = ""
    @FocusState private var noteFocused: Bool

    private var chapter: Gita.Chapter? { Gita.chapter(chapterN) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let chapter {
                header(chapter)
                ScrollViewReader { reader in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(chapter.verses, id: \.n) { verse in
                                row(chapter, verse).id(verse.n)
                            }
                            Text(Gita.translation)
                                .font(.system(size: 10.5 * scale)).foregroundStyle(look.faint)
                                .padding(.horizontal, HubLook.margin).padding(.vertical, 14)
                        }
                        .padding(.bottom, 8)
                    }
                    .onAppear {
                        // After the first layout: a lazy stack can't scroll to a row it hasn't placed yet.
                        guard picked > 0 else { return }
                        let to = picked
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { reader.scrollTo(to, anchor: .top) }
                    }
                    .onChange(of: chapterN) { _, _ in
                        picked = 0
                        editing = nil
                        reader.scrollTo(chapter.verses.first?.n ?? 1, anchor: .top)
                    }
                }
            } else {
                Text("The Geeta's text is missing from this copy of Point.")
                    .font(.system(size: 13 * scale)).foregroundStyle(look.soft)
                    .padding(.horizontal, HubLook.margin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fontDesign(HubLook.shared.design)
        .foregroundStyle(look.ink)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            notes = Gita.notes()   // the file may have been edited elsewhere
        }
    }

    // ─── Chapter header: ‹ 6 › and its name ──────────────────────────────────────

    private func header(_ ch: Gita.Chapter) -> some View {
        HStack(alignment: .center, spacing: 10) {
            step("chevron.left", to: ch.n - 1)
            VStack(alignment: .leading, spacing: 1) {
                Text("CHAPTER \(ch.n)").kerning(1.0)
                    .font(.system(size: 11.5 * scale, weight: .bold)).foregroundStyle(look.head)
                Text(ch.english).font(.system(size: 16 * scale, weight: .semibold)).lineLimit(2)
                Text("\(ch.name) · \(ch.sanskrit)").font(.system(size: 11.5 * scale)).foregroundStyle(look.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
            step("chevron.right", to: ch.n + 1)
        }
        .padding(.horizontal, HubLook.margin).padding(.top, 2).padding(.bottom, 10)
    }

    private func step(_ symbol: String, to n: Int) -> some View {
        Button { chapterN = n } label: {
            Image(systemName: symbol).font(.system(size: 13 * scale, weight: .semibold))
                .frame(width: 26 * scale, height: 26 * scale)
                .background(look.fill, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(Gita.chapter(n) == nil)
        .opacity(Gita.chapter(n) == nil ? 0.3 : 1)
        .help(n < chapterN ? "Previous chapter" : "Next chapter")
    }

    // ─── A verse ─────────────────────────────────────────────────────────────────

    private func row(_ ch: Gita.Chapter, _ v: Gita.Verse) -> some View {
        let key = "\(ch.n).\(v.n)"
        let isPicked = picked == v.n
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(key).font(.system(size: 11 * scale, weight: .bold)).monospacedDigit().foregroundStyle(look.head)
                Spacer(minLength: 0)
                if isPicked, let url = URL(string: "https://www.holy-bhagavad-gita.org/chapter/\(ch.n)/verse/\(v.n)") {
                    // Another translation and a commentary, on the web.
                    Link("Online ↗", destination: url)
                        .font(.system(size: 11 * scale, weight: .semibold)).foregroundStyle(look.head)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(look.fill, in: Capsule())
                }
                if isPicked, editing != v.n {
                    Button(notes[key] == nil ? "Add note" : "Edit note") {
                        draft = notes[key] ?? ""
                        editing = v.n
                        noteFocused = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11 * scale, weight: .semibold)).foregroundStyle(look.head)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(look.fill, in: Capsule())
                }
            }
            Text(v.sa).font(.system(size: 15 * scale)).fixedSize(horizontal: false, vertical: true)
            Text(v.tr).font(.system(size: 12 * scale)).italic().foregroundStyle(look.soft)
                .fixedSize(horizontal: false, vertical: true)
            if !v.en.isEmpty {
                Text(v.en).font(.system(size: 13.5 * scale)).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
            }
            if isPicked { commentaryBlock(ch, v, key) }
            if editing == v.n {
                noteEditor(key)
            } else if let note = notes[key] {
                HStack(alignment: .top, spacing: 8) {
                    Capsule().fill(look.accent).frame(width: 3)
                    Text(note).font(.system(size: 12.5 * scale)).foregroundStyle(look.softOnFill)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 3)
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isPicked ? look.fill : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture {
            guard editing == nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { picked = isPicked ? 0 : v.n }
            if !isPicked { open(ch, v) }
        }
        .padding(.horizontal, HubLook.margin - 12)
    }

    // ─── Commentary under a picked verse ─────────────────────────────────────────

    /// A verse was picked: its commentary, written now if it isn't yet, and the next verse's
    /// meanwhile, so reading on doesn't wait.
    private func open(_ ch: Gita.Chapter, _ v: Gita.Verse) {
        guard Ask.available else { return }
        write(ch, v)
        if let next = ch.verses.first(where: { $0.n == v.n + 1 }) { write(ch, next) }
    }

    private func write(_ ch: Gita.Chapter, _ v: Gita.Verse) {
        let key = "\(ch.n).\(v.n)"
        guard commentary[key] == nil, !writing.contains(key) else { return }
        writing.insert(key)
        failed.remove(key)
        Gita.writeCommentary(ch, v) { text in
            writing.remove(key)
            if let text { commentary[key] = text } else { failed.insert(key) }
        }
    }

    @ViewBuilder private func commentaryBlock(_ ch: Gita.Chapter, _ v: Gita.Verse, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(("Commentary" + (Gita.teacher.map { ", in the way of \($0)" } ?? "")).uppercased()).kerning(0.8)
                    .font(.system(size: 10 * scale, weight: .bold)).foregroundStyle(look.head)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if commentary[key] != nil {
                    Button("Write again") {
                        Gita.dropCommentary(key)
                        commentary[key] = nil
                        write(ch, v)
                    }
                    .buttonStyle(.plain).font(.system(size: 10.5 * scale, weight: .semibold)).foregroundStyle(look.soft)
                }
            }
            if let text = commentary[key] {
                Text(text).font(.system(size: 13 * scale)).lineSpacing(2 * scale)
                    .foregroundStyle(look.softOnFill).fixedSize(horizontal: false, vertical: true)
            } else if !Ask.available {
                Text("Turn on Ask Point in Settings and Point writes a commentary here for each verse you open.")
                    .font(.system(size: 12.5 * scale)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            } else if failed.contains(key) {
                HStack(spacing: 8) {
                    Text("Couldn’t write it just now.").font(.system(size: 12.5 * scale)).foregroundStyle(look.soft)
                    Button("Try again") { write(ch, v) }
                        .buttonStyle(.plain).font(.system(size: 12 * scale, weight: .semibold))
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Writing the commentary…").font(.system(size: 12.5 * scale)).foregroundStyle(look.soft)
                }
                .onAppear { write(ch, v) }
            }
        }
        .padding(.top, 8)
        .transition(.opacity)
    }

    private func noteEditor(_ key: String) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField("Your note on \(key)", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * scale))
                .lineLimit(2...8)
                .focused($noteFocused)
                .padding(8)
                .background(look.fill, in: RoundedRectangle(cornerRadius: 8))
                .onExitCommand { editing = nil }
            HStack(spacing: 8) {
                Button("Cancel") { editing = nil }
                    .buttonStyle(.plain).foregroundStyle(look.soft)
                Button("Save") {
                    Gita.setNote(key, draft)
                    notes = Gita.notes()
                    editing = nil
                }
                .buttonStyle(.plain).fontWeight(.semibold)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(look.fill, in: Capsule())
                .keyboardShortcut(.return, modifiers: .command)
            }
            .font(.system(size: 11.5 * scale))
        }
        .padding(.top, 4)
    }
}
