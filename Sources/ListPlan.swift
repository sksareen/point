// Building today's section of list.md: carry some open items over from earlier days and add new
// ones. Only the text surgery lives here, so it can be tested on its own; PlanToday.swift is the window.
//
// A carried item moves: its line leaves the old day and joins today's, so it is never on the
// list twice. Items you don't carry stay where they are, untouched.

import Foundation

enum ListPlan {
    struct Candidate: Identifiable, Equatable {
        let id: Int          // line number in the text it was read from
        let text: String
        let section: String  // the heading it sits under, "" if none
    }

    /// The list's text, to change and write back. "" when there is no list yet; nil when there is
    /// one but it can't be read (another encoding, a read error), so nothing writes over it.
    static func readForEdit() -> String? {
        if let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) { return text }
        return FileManager.default.fileExists(atPath: LIST_FILE.path) ? nil : ""
    }

    static func heading(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private static func open(_ line: String) -> String? {
        let l = line.trimmingCharacters(in: .whitespaces)
        guard l.hasPrefix("- [ ] ") else { return nil }
        let item = l.dropFirst(6).trimmingCharacters(in: .whitespaces)
        return item.isEmpty ? nil : item
    }

    private static func headingText(_ line: String) -> String? {
        line.hasPrefix("## ") ? line.dropFirst(3).trimmingCharacters(in: .whitespaces) : nil
    }

    /// Open items under any heading but today's, top first.
    static func candidates(in text: String, today: String) -> [Candidate] {
        var section = ""
        var out: [Candidate] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if let h = headingText(line) { section = h; continue }
            if section != today, let item = open(line) { out.append(Candidate(id: i, text: item, section: section)) }
        }
        return out
    }

    static func hasSection(_ text: String, today: String) -> Bool {
        text.components(separatedBy: "\n").contains { headingText($0) == today }
    }

    /// `text` with today's section holding the carried lines and the new items. `carry` is line
    /// numbers from `candidates(in: text)`; anything that isn't an open item there is ignored.
    /// New items already on today's list (whatever their box) are skipped.
    static func build(_ text: String, today: String, carry: Set<Int>, new: [String]) -> String {
        var lines = text.components(separatedBy: "\n")
        var moved: [String] = []
        for i in carry.sorted() where lines.indices.contains(i) {
            if let item = open(lines[i]) { moved.append(item) }
        }
        for i in carry.sorted(by: >) where lines.indices.contains(i) && open(lines[i]) != nil { lines.remove(at: i) }

        // Today's section: find it, or put it above the first heading (below a "# " title, if any).
        var start = lines.firstIndex { headingText($0) == today }
        if start == nil {
            let at = lines.firstIndex { $0.hasPrefix("## ") }
                ?? (lines.lastIndex { $0.hasPrefix("# ") }.map { $0 + 1 } ?? 0)
            var block = ["## \(today)"]
            if at < lines.count, !lines[at].trimmingCharacters(in: .whitespaces).isEmpty { block.append("") }
            if at > 0, !lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { block.insert("", at: 0) }
            lines.insert(contentsOf: block, at: at)
            start = lines[at...].firstIndex { headingText($0) == today }
        }
        guard let start else { return text }
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
        let key = { (s: String) in s.lowercased().trimmingCharacters(in: .whitespaces) }
        var have = Set(lines[start..<end].compactMap { line -> String? in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.range(of: #"^- \[[ xX-]\] "#, options: .regularExpression) != nil else { return nil }
            return key(String(l.dropFirst(6)))
        })
        var add: [String] = []
        for item in moved + new.map({ $0.trimmingCharacters(in: .whitespaces) }) where !item.isEmpty {
            guard have.insert(key(item)).inserted else { continue }
            add.append("- [ ] \(item)")
        }
        // After the section's last item, or straight under the heading.
        let lastItem = lines[start..<end].lastIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- [") }
        lines.insert(contentsOf: add, at: (lastItem ?? start) + 1)
        return lines.joined(separator: "\n")
    }

    /// "- a\n- b", "1. a", "a\nb" → ["a", "b"]: one item per line, list marks stripped.
    static func items(from typed: String) -> [String] {
        typed.components(separatedBy: "\n").compactMap { raw in
            var s = raw.trimmingCharacters(in: .whitespaces)
            if let r = s.range(of: #"^(- \[[ xX-]\] |[-*•] |\d+[.)] )"#, options: .regularExpression) { s.removeSubrange(r) }
            s = s.trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : s
        }
    }
}

/// Changes to list.md asked for in conversation: tick, cross out or delete an item named in words,
/// or add new ones to today. Text in, text out, so it can be tested on its own.
enum ListEdit {
    enum Kind: String { case add, done, drop, remove, undo }
    struct Change: Equatable { let kind: Kind; let item: String }

    /// The line of the item `words` names: the same text, else one containing it, else one with all
    /// its words. Ticked items count only for `undo`; nil if none fits or two fit equally.
    static func find(_ words: String, in lines: [String], kind: Kind) -> Int? {
        let want = norm(words)
        guard !want.isEmpty else { return nil }
        var items: [(Int, String)] = []
        for (i, line) in lines.enumerated() {
            let l = line.trimmingCharacters(in: .whitespaces)
            let isOpen = l.hasPrefix("- [ ] ")
            let isClosed = l.hasPrefix("- [x] ") || l.hasPrefix("- [X] ") || l.hasPrefix("- [-] ")
            guard isOpen || (isClosed && (kind == .undo || kind == .remove)) else { continue }
            items.append((i, norm(String(l.dropFirst(6)))))
        }
        let tiers: [((String) -> Bool)] = [
            { $0 == want },
            { $0.contains(want) || want.contains($0) },
            { item in want.split(separator: " ").allSatisfy { item.contains($0) } },
        ]
        for test in tiers {
            let hits = items.filter { test($0.1) }
            if hits.count == 1 { return hits[0].0 }
            if hits.count > 1 { return nil }
        }
        return nil
    }

    static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[^a-z0-9 ]+"#, with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    /// The new text, and the changes that named nothing on the list.
    static func apply(_ changes: [Change], to text: String, today: String) -> (String, [Change]) {
        var lines = text.components(separatedBy: "\n")
        var missed: [Change] = []
        var adds: [String] = []
        for c in changes {
            if c.kind == .add { adds.append(c.item); continue }
            guard let i = find(c.item, in: lines, kind: c.kind),
                  let r = lines[i].range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) else { missed.append(c); continue }
            switch c.kind {
            case .done: lines[i] = lines[i].replacingCharacters(in: r, with: "- [x] ")
            case .drop: lines[i] = lines[i].replacingCharacters(in: r, with: "- [-] ")
            case .undo: lines[i] = lines[i].replacingCharacters(in: r, with: "- [ ] ")
            case .remove: lines.remove(at: i)
            case .add: break
            }
        }
        var out = lines.joined(separator: "\n")
        if !adds.isEmpty { out = ListPlan.build(out, today: today, carry: [], new: adds) }
        return (out, missed)
    }

    /// ⟦todo add: …⟧, ⟦todo done: …⟧, ⟦todo drop: …⟧, ⟦todo remove: …⟧, ⟦todo undo: …⟧ in an answer.
    static func directives(_ answer: String) -> [Change] {
        guard answer.contains("⟦") else { return [] }
        let re = try! NSRegularExpression(pattern: #"⟦\s*todo\s+(add|done|drop|remove|undo)\s*:\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let ns = answer as NSString
        return re.matches(in: answer, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let k = Kind(rawValue: ns.substring(with: m.range(at: 1)).lowercased()) else { return nil }
            return Change(kind: k, item: ns.substring(with: m.range(at: 2)))
        }
    }
}
