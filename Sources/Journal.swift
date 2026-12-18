import Foundation

/// Writing from the phone into the Obsidian vault's daily note. The vault is the one Obsidian
/// has open (or a "journalVault" path in defaults); the note's folder and name follow the vault's
/// Daily notes settings. Entries are only ever appended, under a "## HH:mm" heading.
enum Journal {
    private static let lock = NSLock()

    /// The vault folder, or nil when there is none to write to.
    static var vault: URL? {
        let fm = FileManager.default
        if let own = UserDefaults.standard.string(forKey: "journalVault"), !own.isEmpty {
            let u = URL(fileURLWithPath: (own as NSString).expandingTildeInPath, isDirectory: true)
            return fm.fileExists(atPath: u.path) ? u : nil
        }
        let config = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
        guard let data = try? Data(contentsOf: config),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = json["vaults"] as? [String: [String: Any]] else { return nil }
        let picked = vaults.values
            .filter { ($0["path"] as? String).map { fm.fileExists(atPath: $0) } ?? false }
            .sorted { a, b in
                let ao = a["open"] as? Bool == true, bo = b["open"] as? Bool == true
                if ao != bo { return ao }
                return ((a["ts"] as? NSNumber)?.doubleValue ?? 0) > ((b["ts"] as? NSNumber)?.doubleValue ?? 0)
            }.first
        return (picked?["path"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static var on: Bool { vault != nil }

    /// The folder the daily notes are in (the vault itself when Daily notes names none). Ask
    /// Point may read it, with memory on.
    static var folder: URL? {
        guard let vault else { return nil }
        let f = settings(vault).folder
        return f.isEmpty ? vault : vault.appendingPathComponent(f, isDirectory: true)
    }
    /// How a day's note is named, as a moment.js pattern ("YYYY-MM-DD").
    static var nameFormat: String { vault.map { settings($0).format } ?? "YYYY-MM-DD" }

    /// The vault's Daily notes settings: folder, moment-style format, template.
    private static func settings(_ vault: URL) -> (folder: String, format: String, template: String) {
        let file = vault.appendingPathComponent(".obsidian/daily-notes.json")
        let json = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        guard let json else { return ("Journal", "YYYY-MM-DD", "") }
        let format = (json["format"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "YYYY-MM-DD"
        let folder = (json["folder"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return (folder, format, json["template"] as? String ?? "")
    }

    /// A date written the way moment.js would: YYYY YY MMMM MMM MM M DDDD? DD D dddd ddd, [literal].
    static func format(_ date: Date, _ pattern: String) -> String {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day, .weekday], from: date)
        let en = DateFormatter(); en.locale = Locale(identifier: "en_US_POSIX")
        let pad = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        let tokens: [(String, () -> String)] = [
            ("YYYY", { String(c.year!) }), ("YY", { String(String(c.year!).suffix(2)) }),
            ("MMMM", { en.monthSymbols[c.month! - 1] }), ("MMM", { en.shortMonthSymbols[c.month! - 1] }),
            ("MM", { pad(c.month!) }), ("M", { "\(c.month!)" }),
            ("dddd", { en.weekdaySymbols[c.weekday! - 1] }), ("ddd", { en.shortWeekdaySymbols[c.weekday! - 1] }),
            ("DD", { pad(c.day!) }), ("D", { "\(c.day!)" }),
        ]
        var out = "", rest = Substring(pattern)
        outer: while let ch = rest.first {
            if ch == "[" {
                if let close = rest.firstIndex(of: "]") {
                    out += rest[rest.index(after: rest.startIndex)..<close]; rest = rest[rest.index(after: close)...]; continue
                }
            }
            for (t, v) in tokens where rest.hasPrefix(t) { out += v(); rest = rest.dropFirst(t.count); continue outer }
            out.append(ch); rest = rest.dropFirst()
        }
        return out
    }

    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    static func date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return Calendar.current.startOfDay(for: Date()) }
        return day.date(from: s)
    }

    /// The vault-relative path of the daily note for a date.
    static func relativePath(_ vault: URL, _ date: Date) -> String {
        let s = settings(vault)
        let name = format(date, s.format) + ".md"
        return s.folder.isEmpty ? name : s.folder + "/" + name
    }

    /// What the page shows for a date: the note, its path, and the nearest days that have notes.
    static func state(_ dateString: String?) -> [String: Any] {
        guard let vault, let date = date(dateString) else { return ["on": false] }
        let rel = relativePath(vault, date)
        let text = (try? String(contentsOf: vault.appendingPathComponent(rel), encoding: .utf8)) ?? ""
        var out: [String: Any] = ["on": true, "vault": vault.lastPathComponent, "path": rel, "date": day.string(from: date), "text": text]
        let fm = FileManager.default, cal = Calendar.current
        let near = { (step: Int) -> String? in
            for i in 1...400 {
                guard let d = cal.date(byAdding: .day, value: step * i, to: date) else { return nil }
                if step > 0 && d > Date() { return nil }
                if fm.fileExists(atPath: vault.appendingPathComponent(relativePath(vault, d)).path) { return day.string(from: d) }
            }
            return nil
        }
        if let p = near(-1) { out["prev"] = p }
        if let n = near(1) { out["next"] = n }
        return out
    }

    /// Adds an entry to the day's note, creating it (from a simple template) if it is not there.
    static func append(_ text: String, dateString: String?) -> (ok: Bool, said: String, state: [String: Any]) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return (false, "Nothing to save", [:]) }
        guard let vault else { return (false, "No Obsidian vault found", [:]) }
        guard let date = date(dateString) else { return (false, "Bad date", [:]) }
        let rel = relativePath(vault, date)
        let file = vault.appendingPathComponent(rel)
        let time = DateFormatter(); time.dateFormat = "HH:mm"
        let fm = FileManager.default
        lock.lock(); defer { lock.unlock() }
        do {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: file.path) {
                try Data(starter(vault, date, title: file.deletingPathExtension().lastPathComponent).utf8).write(to: file, options: .withoutOverwriting)
            }
            let existing = (try? Data(contentsOf: file)) ?? Data()
            var entry = "## \(time.string(from: Date()))\n\n\(body)\n"
            if !existing.isEmpty {
                entry = (existing.last == UInt8(ascii: "\n") ? "\n" : "\n\n") + entry
            }
            let h = try FileHandle(forWritingTo: file)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data(entry.utf8))
        } catch {
            return (false, "Couldn’t save: \(error.localizedDescription)", [:])
        }
        return (true, "Saved to \(rel)", state(day.string(from: date)))
    }

    /// Writes a day's whole note, as edited in Point. `expected` is the note as it was when the
    /// editing began: if Obsidian (or the phone) changed it since, nothing is written.
    static func replace(_ text: String, dateString: String?, expected: String) -> (ok: Bool, said: String, state: [String: Any]) {
        guard let vault else { return (false, "No Obsidian vault found", [:]) }
        guard let date = date(dateString) else { return (false, "Bad date", [:]) }
        let rel = relativePath(vault, date)
        let file = vault.appendingPathComponent(rel)
        lock.lock(); defer { lock.unlock() }
        let now = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard now == expected else {
            return (false, "This day\u{2019}s note changed meanwhile. Your edit is kept: open the day again to edit it.", [:])
        }
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { body += "\n" }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: file, options: .atomic)
        } catch {
            return (false, "Couldn\u{2019}t save: \(error.localizedDescription)", [:])
        }
        return (true, "Saved changes to \(rel)", state(day.string(from: date)))
    }

    /// The configured template's text with {{date}} and {{title}} filled, if that is all it asks for.
    private static func starter(_ vault: URL, _ date: Date, title: String) -> String {
        let t = settings(vault).template.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return "" }
        let file = vault.appendingPathComponent(t.hasSuffix(".md") ? t : t + ".md")
        guard var text = try? String(contentsOf: file, encoding: .utf8) else { return "" }
        text = text.replacingOccurrences(of: "{{date}}", with: day.string(from: date)).replacingOccurrences(of: "{{title}}", with: title)
        if text.contains("{{") || text.contains("<%") { return "" }
        return text
    }

    // ─── Note names, for [[link]] suggestions ───
    private static var cachedNames: [String] = []
    private static var cachedAt = Date.distantPast

    static func names() -> [String] {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(cachedAt) < 60 { return cachedNames }
        guard let vault else { return [] }
        var found: [(String, Date)] = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        if let e = FileManager.default.enumerator(at: vault, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                if u.lastPathComponent == ".trash" || u.lastPathComponent == ".obsidian" { e.skipDescendants(); continue }
                guard u.pathExtension == "md" else { continue }
                let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                found.append((u.deletingPathExtension().lastPathComponent, m))
                if found.count > 20000 { break }
            }
        }
        // Most recently touched first, so the likely links come up first.
        var seen = Set<String>()
        cachedNames = found.sorted { $0.1 > $1.1 }.map(\.0).filter { seen.insert($0).inserted }.prefix(2000).map { $0 }
        cachedAt = Date()
        return cachedNames
    }
}
