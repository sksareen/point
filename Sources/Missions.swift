// Missions: the few things you are really working toward, in your own words, one per line in
// missions.md ("- Name: what it covers"). Every to-do on the list is sorted under one of them, or
// under Maintenance (the routine that keeps life running) or Misc (the rest), so Today can show
// where a day's items go and which mission has nothing on it.
//
// Claude does the sorting, a batch at a time, off the main thread. A label you set by hand
// (right-click an item, drag it to another mission, or say so in Chat) sticks, and the last few
// go along with the next batch as examples, so the sorting picks up how you see things. Labels
// live in mission-labels.json, keyed by the item's words, so list.md stays exactly as whatever
// else edits it left it.
//
// With no missions.md, none of this runs.

import AppKit

enum Missions {
    struct Mission: Equatable { let name: String; let about: String }
    struct Item: Equatable { let line: Int; let text: String; let open: Bool; let section: String }

    static let maintenance = "Maintenance", misc = "Misc"
    static var file: URL { POINT_DIR.appendingPathComponent("missions.md") }
    private static var labelsFile: URL { POINT_DIR.appendingPathComponent("mission-labels.json") }
    /// New labels landed, or one was changed by hand: redraw what shows them.
    static let changed = Notification.Name("PointMissionsChanged")

    // One colour per mission, in the order they're written: (on a dark or tinted window, on a light one).
    private static let palette: [(NSColor, NSColor)] = [
        (NSColor(srgbRed: 1.00, green: 0.84, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.60, green: 0.42, blue: 0.00, alpha: 1)),
        (NSColor(srgbRed: 1.00, green: 0.70, blue: 0.84, alpha: 1), NSColor(srgbRed: 0.69, green: 0.13, blue: 0.42, alpha: 1)),
        (NSColor(srgbRed: 0.49, green: 0.94, blue: 0.75, alpha: 1), NSColor(srgbRed: 0.04, green: 0.48, blue: 0.35, alpha: 1)),
        (NSColor(srgbRed: 1.00, green: 0.69, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.66, green: 0.29, blue: 0.00, alpha: 1)),
        (NSColor(srgbRed: 0.79, green: 0.71, blue: 1.00, alpha: 1), NSColor(srgbRed: 0.36, green: 0.25, blue: 0.71, alpha: 1)),
    ]

    // ─── The missions ─────────────────────────────────────────────────────────

    static func all() -> [Mission] { parse((try? String(contentsOf: file, encoding: .utf8)) ?? "") }
    static var on: Bool { !all().isEmpty }

    /// "- Name: what it covers" lines; "#" lines are comments. At most one per colour.
    static func parse(_ text: String) -> [Mission] {
        var out: [Mission] = []
        for raw in text.components(separatedBy: "\n") {
            var l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty, !l.hasPrefix("#") else { continue }
            if let r = l.range(of: #"^([-*•] |\d+[.)] )"#, options: .regularExpression) { l.removeSubrange(r) }
            let parts = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = parts.first, !name.isEmpty, name.count <= 24,
                  !same(name, maintenance), !same(name, misc), !out.contains(where: { same($0.name, name) }) else { continue }
            out.append(Mission(name: name, about: parts.count > 1 ? parts[1] : ""))
            if out.count == palette.count { break }
        }
        return out
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// Every label an item can carry: the missions in order, then Maintenance and Misc.
    static func labelNames(_ missions: [Mission]? = nil) -> [String] {
        (missions ?? all()).map(\.name) + [maintenance, misc]
    }

    /// "marathon", "the marathon one", "misc" → the label's own spelling; nil if it names none or two.
    static func resolve(_ words: String, among names: [String]? = nil) -> String? {
        let names = names ?? labelNames()
        let bare = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }   // "Life’s goal" = "life's goal"
        let want = bare(words)
        guard !want.isEmpty else { return nil }
        if let exact = names.first(where: { bare($0) == want }) { return exact }
        let hits = names.filter { want.contains(bare($0)) || bare($0).contains(want) }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The colour of the mission in that place (they go round after the fifth).
    static func color(at index: Int, onLight: Bool = false) -> NSColor {
        let pair = palette[((index % palette.count) + palette.count) % palette.count]
        return onLight ? pair.1 : pair.0
    }

    static func color(for label: String?, missions: [Mission]? = nil, onLight: Bool = false) -> NSColor? {
        guard let label, let i = (missions ?? all()).firstIndex(where: { same($0.name, label) }) else { return nil }
        return onLight ? palette[i].1 : palette[i].0
    }

    // ─── Labels ───────────────────────────────────────────────────────────────

    private static let lock = NSLock()
    private static var loaded: [String: String]?

    /// How an item is looked up: its words, lowercased, spaces evened out.
    static func key(_ item: String) -> String {
        item.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }

    private static func withLabels<T>(_ work: (inout [String: String]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if loaded == nil {
            loaded = (try? Data(contentsOf: labelsFile))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        }
        return work(&loaded!)
    }

    private static func merge(_ new: [String: String]) {
        guard !new.isEmpty else { return }
        let data = withLabels { d -> Data? in
            d.merge(new) { _, n in n }
            return try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
        }
        try? data?.write(to: labelsFile, options: .atomic)
    }

    /// The item's label, if it has one that still exists.
    static func label(for item: String, names: [String]? = nil) -> String? {
        guard let raw = withLabels({ $0[key(item)] }) else { return nil }
        return (names ?? labelNames()).first { same($0, raw) }
    }

    /// A label set by hand. It stays until changed by hand again, and teaches the next sorting.
    static func set(_ item: String, to label: String) {
        merge([key(item): label])
        learn([(item, label)])
        NotificationCenter.default.post(name: changed, object: nil)
    }

    // The last items sorted by hand: [["item": words, "label": name]], newest last.
    private static var examplesFile: URL { POINT_DIR.appendingPathComponent("mission-examples.json") }
    private static let examplesKept = 40

    static func examples(names: [String]? = nil) -> [(item: String, label: String)] {
        let names = names ?? labelNames()
        let raw = (try? Data(contentsOf: examplesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
        return raw.compactMap { e in
            guard let item = e["item"], let label = e["label"], let name = names.first(where: { same($0, label) }) else { return nil }
            return (item, name)
        }
    }

    private static func learn(_ new: [(item: String, label: String)]) {
        lock.lock(); defer { lock.unlock() }
        var raw = (try? Data(contentsOf: examplesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
        for (item, label) in new {
            raw.removeAll { key($0["item"] ?? "") == key(item) }
            raw.append(["item": item, "label": label])
        }
        if let data = try? JSONSerialization.data(withJSONObject: Array(raw.suffix(examplesKept)), options: [.prettyPrinted]) {
            try? data.write(to: examplesFile, options: .atomic)
        }
    }

    // ─── The list, read for missions ──────────────────────────────────────────

    /// Every ticked, crossed-out or open item, with the day it sits under.
    static func items(in text: String) -> [Item] {
        var section = ""
        var out: [Item] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("## ") { section = l.dropFirst(3).trimmingCharacters(in: .whitespaces); continue }
            guard l.range(of: #"^- \[[ xX-]\] "#, options: .regularExpression) != nil else { continue }
            let words = l.dropFirst(6).trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { out.append(Item(line: i, text: words, open: l.hasPrefix("- [ ] "), section: section)) }
        }
        return out
    }

    /// What to do next, in order. The first open to-do of each mission leads, so mission work is
    /// always on top: one planned for today if the mission has one, else its first anywhere on the
    /// list. Missions with something planned today go first, in their order, then the others. After
    /// them, the rest of what is planned for today; with nothing planned, the first Maintenance item.
    /// The list shows these on top, and the first one is what the Now card offers to start.
    static func nextUp(in text: String, missions: [Mission]? = nil, today: String = ListPlan.heading(for: Date())) -> [Item] {
        let missions = missions ?? all()
        let names = labelNames(missions)
        let open = items(in: text).filter(\.open)
        let label = { (item: Item) in Self.label(for: item.text, names: names) }
        let planned = open.filter { $0.section == today }
        var plannedPicks: [Item] = [], laterPicks: [Item] = []
        for m in missions {
            if let item = planned.first(where: { label($0) == m.name }) { plannedPicks.append(item) }
            else if let item = open.first(where: { label($0) == m.name }) { laterPicks.append(item) }
        }
        var out = plannedPicks + laterPicks
        let shown = Set(out.map(\.line))
        if planned.isEmpty {
            if let chore = open.first(where: { label($0) == maintenance }) { out.append(chore) }
        } else {
            out += planned.filter { !shown.contains($0.line) }
        }
        return out
    }

    /// Open items per label across the whole list, in label order, and how many are still unsorted.
    static func counts(in text: String, missions: [Mission]? = nil) -> (labels: [(name: String, open: Int)], unsorted: Int) {
        let names = labelNames(missions)
        var tally: [String: Int] = [:]
        var unsorted = 0
        for item in items(in: text) where item.open {
            if let l = label(for: item.text, names: names) { tally[l, default: 0] += 1 } else { unsorted += 1 }
        }
        return (names.map { ($0, tally[$0] ?? 0) }, unsorted)
    }

    /// The list by mission instead of by day: each label in order with its items (open ones first),
    /// then what isn't sorted yet under nil. Every mission is there even when empty; Maintenance,
    /// Misc and the unsorted only when they hold something.
    static func groups(in text: String, missions: [Mission]) -> [(label: String?, items: [Item])] {
        let names = labelNames(missions)
        var by: [String: [Item]] = [:]
        var unsorted: [Item] = []
        for item in items(in: text) {
            if let l = label(for: item.text, names: names) { by[l, default: []].append(item) } else { unsorted.append(item) }
        }
        let openFirst = { (items: [Item]) in items.filter(\.open) + items.filter { !$0.open } }
        var out: [(String?, [Item])] = []
        for (i, name) in names.enumerated() {
            let items = by[name] ?? []
            if i < missions.count || !items.isEmpty { out.append((name, openFirst(items))) }
        }
        if !unsorted.isEmpty { out.append((nil, openFirst(unsorted))) }
        return out
    }

    // ─── Sorting ──────────────────────────────────────────────────────────────

    // Main thread only.
    private static var sorting = false
    private static var tried: Set<String> = []          // asked about this launch, came back with nothing
    private static var retryAfter = Date.distantPast

    /// Items on the list with no label yet, each once.
    static func unsorted(in text: String, missions: [Mission]) -> [String] {
        let names = labelNames(missions)
        var seen = Set<String>()
        return items(in: text).map(\.text).filter { label(for: $0, names: names) == nil && seen.insert(key($0)).inserted }
    }

    /// Sort whatever on the list has no label yet: one Claude call for the lot, off the main
    /// thread. `changed` is posted when labels land. Call it on the main thread, as often as you like.
    static func catchUp() {
        let missions = all()
        guard !missions.isEmpty, !sorting, Date() >= retryAfter else { return }
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        let need = unsorted(in: text, missions: missions).filter { !tried.contains(key($0)) }
        guard !need.isEmpty else { return }
        sorting = true
        let batch = Array(need.prefix(60))
        DispatchQueue.global(qos: .utility).async {
            let got = sort(batch, missions: missions)
            DispatchQueue.main.async {
                sorting = false
                guard let got else { retryAfter = Date().addingTimeInterval(120); return }
                for item in batch where got[key(item)] == nil { tried.insert(key(item)) }
                if !got.isEmpty {
                    merge(got)
                    NotificationCenter.default.post(name: changed, object: nil)
                }
                if need.count > batch.count { catchUp() }
            }
        }
    }

    /// The same, now, on the calling thread (not the main one). How many items got a label; nil if Claude didn't answer.
    static func sortNow() -> Int? {
        let missions = all()
        guard !missions.isEmpty else { return 0 }
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        let need = Array(unsorted(in: text, missions: missions).prefix(60))
        guard !need.isEmpty else { return 0 }
        guard let got = sort(need, missions: missions) else { return nil }
        merge(got)
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
        return got.count
    }

    /// The labels as a sorting prompt lists them.
    private static func labelLines(_ missions: [Mission]) -> [String] {
        missions.map { "- \($0.name)" + ($0.about.isEmpty ? "" : ": \($0.about)") } + [
            "- \(maintenance): the routine that keeps life running, such as exercise, sleep, food, groceries, chores, health, daily habits",
            "- \(misc): anything that fits none of the above",
        ]
    }

    static func sortPrompt(_ items: [String], missions: [Mission]) -> String {
        let labels = labelLines(missions)
        let names = labelNames(missions)
        let taught = examples(names: names).suffix(20).map { "- \($0.item) \u{2192} \($0.label)" }
        let lead = taught.isEmpty ? "" : "\nThe person sorted these themselves. Follow their lead:\n" + taught.joined(separator: "\n") + "\n"
        return """
        Sort each to-do under exactly one label. The first \(missions.count) labels are the person's missions. \
        Put a to-do under a mission only when its own words say it moves that mission forward. Judge each to-do \
        alone, not by its neighbours. Sharing a person, a place or a word with a mission is not enough: a gift, \
        a call or an errand is not part of a mission unless it says so. An errand, a habit or a personal task \
        that serves no mission is \(maintenance) or \(misc); when it could go either way, use \(misc).

        Labels:
        \(labels.joined(separator: "\n"))
        \(lead)
        To-dos:
        \(items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        Reply with one line per to-do, exactly like "3: Label". Nothing else.
        """
    }

    /// "3: Label" lines → each line's place in the list (from 0) and its label. Lines that name no label are skipped.
    static func parseNumbered(_ reply: String, count: Int, names: [String]) -> [Int: String] {
        var out: [Int: String] = [:]
        let re = try! NSRegularExpression(pattern: #"^\s*(\d+)\s*[:.)\-]\s*(.+?)\s*$"#, options: .anchorsMatchLines)
        let ns = reply as NSString
        for m in re.matches(in: reply, range: NSRange(location: 0, length: ns.length)) {
            guard let n = Int(ns.substring(with: m.range(at: 1))), n >= 1, n <= count,
                  let label = resolve(ns.substring(with: m.range(at: 2)), among: names) else { continue }
            out[n - 1] = label
        }
        return out
    }

    /// The same, as the items' keys and their labels.
    static func parseSorted(_ reply: String, items: [String], missions: [Mission]) -> [String: String] {
        var out: [String: String] = [:]
        for (i, label) in parseNumbered(reply, count: items.count, names: labelNames(missions)) { out[key(items[i])] = label }
        return out
    }

    private static func sort(_ items: [String], missions: [Mission]) -> [String: String]? {
        guard let reply = Agents.quick(sortPrompt(items, missions: missions), timeout: 45) else { return nil }
        return parseSorted(reply, items: items, missions: missions)
    }

    // ─── Sorting what was on screen (MissionTime) ─────────────────────────────

    /// The same labels, for things the person had in front of them, each written "App: what its
    /// window showed". `taught` are the rules they set by hand, one per line.
    static func activityPrompt(_ things: [String], taught: [String], missions: [Mission]) -> String {
        let names = labelNames(missions)
        // To-dos already under a label show what that label looks like day to day.
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        let todos = items(in: text).filter(\.open).compactMap { item -> String? in
            guard let label = label(for: item.text, names: names), label != misc else { return nil }
            return "- \(item.text) [\(label)]"
        }.prefix(25)
        let context = todos.isEmpty ? "" : "\nSome of their to-dos, already sorted, to show what each label covers:\n" + todos.joined(separator: "\n") + "\n"
        let lead = taught.isEmpty ? "" : "\nThe person sorted these themselves. Follow their lead:\n" + taught.suffix(30).joined(separator: "\n") + "\n"
        return """
        Below are things one person had in front of them on their computer: the app, then what its window was \
        showing (a page or document title, or the project of a coding chat). Sort each under exactly one label. \
        The first \(missions.count) labels are the person's missions. Put a thing under a mission only when the \
        app or the title itself shows it is work on that mission: the project, document, page or people it names. \
        A tool, a feed, an inbox, a search, a chat app or a new tab with no sign of which mission it serves is \
        \(misc). So is an app with nothing after its name, and anything for fun. Judge each thing alone.

        Labels:
        \(labelLines(missions).joined(separator: "\n"))
        \(context)\(lead)
        Things:
        \(things.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        Reply with one line per thing, exactly like "3: Label". Nothing else.
        """
    }

    /// One Claude call for the lot: each thing's place in the list and its label. Nil if Claude didn't answer.
    /// The larger model: on window titles the small one was right most of the time but not steadily.
    static func sortActivity(_ things: [String], taught: [String], missions: [Mission]) -> [Int: String]? {
        guard let reply = Agents.quick(activityPrompt(things, taught: taught, missions: missions), model: "sonnet", timeout: 90) else { return nil }
        return parseNumbered(reply, count: things.count, names: labelNames(missions))
    }

    // ─── Chat ─────────────────────────────────────────────────────────────────

    /// What Ask Point is told about the missions. Each to-do in its prompt carries its label in brackets.
    static func promptSection() -> String {
        let missions = all()
        guard !missions.isEmpty else { return "" }
        return "\nTheir missions, the few things they are really working toward:\n"
            + missions.map { "- \($0.name)" + ($0.about.isEmpty ? "" : ": \($0.about)") }.joined(separator: "\n")
            + "\nEvery to-do is sorted under one of these, or under \(maintenance) (routine upkeep) or \(misc); "
            + "the label is in brackets after each item above. When they ask what to do, put mission items first, "
            + "and say so plainly when a mission has nothing open. If they say an item belongs under another label, "
            + "add a line exactly like ⟦mission: words from the item = Label⟧.\n"
    }

    /// ⟦mission: words from the item = Label⟧ lines in an answer.
    static func directives(_ answer: String) -> [(item: String, label: String)] {
        guard answer.contains("⟦") else { return [] }
        let re = try! NSRegularExpression(pattern: #"⟦\s*mission\s*:\s*([^=⟧]+?)\s*=\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let ns = answer as NSString
        return re.matches(in: answer, range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)))
        }
    }

    /// Carries those out against the list as it is now. Returns the ones that named no item or no label.
    static func apply(_ moves: [(item: String, label: String)]) -> [String] {
        guard !moves.isEmpty else { return [] }
        let lines = ((try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        var missed: [String] = []
        var new: [String: String] = [:]
        var taught: [(String, String)] = []
        for move in moves {
            guard let label = resolve(move.label), let i = ListEdit.find(move.item, in: lines, kind: .undo),
                  let r = lines[i].range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) else { missed.append(move.item); continue }
            let words = String(lines[i][r.upperBound...]).trimmingCharacters(in: .whitespaces)
            new[key(words)] = label
            taught.append((words, label))
        }
        if !new.isEmpty {
            merge(new)
            learn(taught)
            NotificationCenter.default.post(name: changed, object: nil)
        }
        return missed
    }
}
