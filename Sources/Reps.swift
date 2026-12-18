// Reps: how often you put something in front of people who can judge it, and what you learned
// from it. A rep is a to-do that does that once it is done: work that goes out (ship), a bold
// position others can hold you to (claim), or a request for someone to judge your work (ask).
//
// Every item on the list is tagged as one of those or as none, by Claude, a batch at a time, the
// way Missions sorts them. A tag you correct (say so in Chat) sticks, and the last few go along
// with the next batch as examples. Tags live in rep-kinds.json, keyed by the item's words, so
// list.md stays exactly as whatever else edits it left it.
//
// When an item tagged as a rep becomes ticked, wherever the tick was made, one line goes into
// reps.jsonl (day, item, kind). Point then asks through the dot what happened and what you
// learned; what you say you learned is kept in lessons.md, one dated line each. Chat knows the
// week's count and the recent lessons, and groups them when you ask for a weekly review.
//
// Runs only when missions are on (see Missions.swift).

import AppKit

enum Reps {
    enum Kind: String, CaseIterable {
        case ship, claim, ask, none
        var isRep: Bool { self != .none }

        /// "ship", "Ships.", "a feedback ask" → the kind; nil if the words name none of them, or two.
        init?(words: String) {
            let tokens = words.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            var hits = Set<Kind>()
            for t in tokens {
                if let k = Kind(rawValue: t) ?? Kind(rawValue: String(t.dropLast(t.hasSuffix("s") ? 1 : 0))) { hits.insert(k) }
                else if t == "feedback" { hits.insert(.ask) }
            }
            guard hits.count == 1, let k = hits.first else { return nil }
            self = k
        }
    }

    /// One line of reps.jsonl. `page` is the day heading the item sat under when it was ticked.
    struct Rep: Equatable { let day: String; let item: String; let kind: Kind; let page: String }
    struct Week: Equatable {
        let ships: Int, claims: Int, asks: Int
        let reps: [Rep]
        var total: Int { reps.count }
    }
    struct Lesson: Equatable { let day: String; let text: String; let rep: String? }
    /// An item on the list, as Reps reads it. A crossed-out item is neither open nor ticked.
    struct Entry: Equatable { let text: String; let page: String; let open: Bool; let ticked: Bool }

    /// A rep was counted, tags landed, or a lesson was saved: redraw what shows them.
    static let changed = Notification.Name("PointRepsChanged")

    private static var kindsFile: URL { POINT_DIR.appendingPathComponent("rep-kinds.json") }
    private static var examplesFile: URL { POINT_DIR.appendingPathComponent("rep-examples.json") }
    private static var ticksFile: URL { POINT_DIR.appendingPathComponent("rep-ticks.json") }
    static var repsFile: URL { POINT_DIR.appendingPathComponent("reps.jsonl") }
    static var lessonsFile: URL { POINT_DIR.appendingPathComponent("lessons.md") }

    private static let lock = NSRecursiveLock()

    private static func day(_ d: Date) -> String { ListPlan.heading(for: d) }

    private static func date(_ day: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    private static func readList() -> String? { try? String(contentsOf: LIST_FILE, encoding: .utf8) }

    // ─── Kinds ────────────────────────────────────────────────────────────────

    private static var loaded: [String: String]?

    private static func withKinds<T>(_ work: (inout [String: String]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if loaded == nil {
            loaded = (try? Data(contentsOf: kindsFile))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        }
        return work(&loaded!)
    }

    private static func merge(_ new: [String: Kind]) {
        guard !new.isEmpty else { return }
        let data = withKinds { d -> Data? in
            for (k, v) in new { d[k] = v.rawValue }
            return try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
        }
        try? data?.write(to: kindsFile, options: .atomic)
    }

    /// The item's kind; nil if it hasn't been tagged yet.
    static func kind(for item: String) -> Kind? {
        withKinds { $0[Missions.key(item)] }.flatMap(Kind.init(rawValue:))
    }

    /// A kind set by hand. It stays until changed by hand again, teaches the next tagging, and the
    /// count follows it: a rep that turns out to be none is taken off, one that was missed is added.
    /// Main thread.
    static func set(_ item: String, to kind: Kind) {
        merge([Missions.key(item): kind])
        learn([(item, kind)])
        lock.lock()
        let old = reps()
        let new = old.compactMap { r -> Rep? in
            guard Missions.key(r.item) == Missions.key(item) else { return r }
            return kind.isRep ? Rep(day: r.day, item: r.item, kind: kind, page: r.page) : nil
        }
        if new != old { write(new) }
        lock.unlock()
        settle(ask: false)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The same, for an item named in words: the one on the list they fit. False if none or two do.
    @discardableResult
    static func correct(_ words: String, to kind: Kind) -> Bool {
        let lines = (readList() ?? "").components(separatedBy: "\n")
        if let i = ListEdit.find(words, in: lines, kind: .undo),
           let r = lines[i].range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) {
            set(String(lines[i][r.upperBound...]).trimmingCharacters(in: .whitespaces), to: kind)
            return true
        }
        guard self.kind(for: words) != nil else { return false }   // no longer on the list, but known
        set(words, to: kind)
        return true
    }

    // The last items tagged by hand: [["item": words, "kind": kind]], newest last.
    private static let examplesKept = 40

    static func examples() -> [(item: String, kind: Kind)] {
        let raw = (try? Data(contentsOf: examplesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
        return raw.compactMap { e in
            guard let item = e["item"], let kind = e["kind"].flatMap(Kind.init(rawValue:)) else { return nil }
            return (item, kind)
        }
    }

    private static func learn(_ new: [(item: String, kind: Kind)]) {
        lock.lock(); defer { lock.unlock() }
        var raw = (try? Data(contentsOf: examplesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
        for (item, kind) in new {
            raw.removeAll { Missions.key($0["item"] ?? "") == Missions.key(item) }
            raw.append(["item": item, "kind": kind.rawValue])
        }
        if let data = try? JSONSerialization.data(withJSONObject: Array(raw.suffix(examplesKept)), options: [.prettyPrinted]) {
            try? data.write(to: examplesFile, options: .atomic)
        }
    }

    // ─── The list, read for reps ──────────────────────────────────────────────

    static func entries(in text: String) -> [Entry] {
        let lines = text.components(separatedBy: "\n")
        return Missions.items(in: text).map { item in
            let l = lines[item.line].trimmingCharacters(in: .whitespaces)
            return Entry(text: item.text, page: item.section, open: item.open, ticked: l.hasPrefix("- [x] ") || l.hasPrefix("- [X] "))
        }
    }

    /// What makes an item one item: its words and the day it sits under. The same words on a later
    /// day are a new item.
    static func id(_ item: String, page: String) -> String { page + "|" + Missions.key(item) }

    /// Ticked items that weren't ticked the last time Point looked: their ids.
    static func newTicks(in text: String, seen: [String: String]) -> [String] {
        var out: [String] = []
        for e in entries(in: text) where e.ticked {
            let i = id(e.text, page: e.page)
            if seen[i] == nil, !out.contains(i) { out.append(i) }
        }
        return out
    }

    /// The reps to record: ticked items Point saw become ticked (`ticks` has the day), tagged as a
    /// rep, with no line yet. The same words count once in any six days, so an item that is
    /// unticked, moved to another day and ticked again is still one rep.
    static func uncounted(in text: String, ticks: [String: String], counted: [Rep], kind: (String) -> Kind?) -> [Rep] {
        var out: [Rep] = []
        var have = Set(counted.map { id($0.item, page: $0.page) })
        for e in entries(in: text) where e.ticked {
            let i = id(e.text, page: e.page)
            guard let day = ticks[i], !day.isEmpty, !have.contains(i), let k = kind(e.text), k.isRep else { continue }
            let floor = date(day).map { self.day($0.addingTimeInterval(-6 * 86400)) } ?? day
            let key = Missions.key(e.text)
            guard !(counted + out).contains(where: { Missions.key($0.item) == key && $0.day >= floor }) else { continue }
            have.insert(i)
            out.append(Rep(day: day, item: e.text, kind: k, page: e.page))
        }
        return out
    }

    /// Ticks taken back today: items still on the list under the same day, no longer ticked,
    /// whose tick Point saw today. A tick made by mistake shouldn't stay counted. Gives the reps
    /// to keep (those items' reps dated today go) and the ids to forget in rep-ticks.json, so a
    /// real tick later counts on its own day.
    static func untaken(in text: String, ticks: [String: String], counted: [Rep], today: String) -> (reps: [Rep], forget: [String]) {
        var ticked = Set<String>(), unticked = Set<String>()
        for e in entries(in: text) {
            let i = id(e.text, page: e.page)
            if e.ticked { ticked.insert(i) } else { unticked.insert(i) }
        }
        // The same words twice under one day, one of them ticked, still count as ticked.
        let back = unticked.subtracting(ticked)
        let reps = counted.filter { !($0.day == today && back.contains(id($0.item, page: $0.page))) }
        let gone = Set(counted.filter { $0.day == today }.map { id($0.item, page: $0.page) }).intersection(back)
        let forget = back.filter { ticks[$0] == today || gone.contains($0) }.sorted()
        return (reps, forget)
    }

    // ─── Counting ─────────────────────────────────────────────────────────────

    // rep-ticks.json: every ticked item Point has seen, by id, with the day it saw the tick. Items
    // already ticked when Point first looked carry "" and never count.
    private static func ticks() -> [String: String]? {
        (try? Data(contentsOf: ticksFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
    }

    /// The day each ticked item was seen ticked, by `id`.
    static func tickDays() -> [String: String] { ticks() ?? [:] }

    static func parseReps(_ text: String) -> [Rep] {
        text.split(separator: "\n").compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String],
                  let day = o["day"], let item = o["item"], let kind = o["kind"].flatMap(Kind.init(rawValue:)), kind.isRep else { return nil }
            return Rep(day: day, item: item, kind: kind, page: o["page"] ?? "")
        }
    }

    static func line(_ r: Rep) -> String {
        let o = ["day": r.day, "item": r.item, "kind": r.kind.rawValue, "page": r.page]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Every rep counted so far, oldest first.
    static func reps() -> [Rep] { parseReps((try? String(contentsOf: repsFile, encoding: .utf8)) ?? "") }

    private static func write(_ reps: [Rep]) {
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        try? Data((reps.map(line).joined(separator: "\n") + (reps.isEmpty ? "" : "\n")).utf8).write(to: repsFile, options: .atomic)
    }

    /// Remember which items are ticked now. The first time, that is all it does: nothing ticked
    /// before Point started counting is a rep.
    private static func noticeTicks(in text: String) {
        lock.lock(); defer { lock.unlock() }
        let saved = ticks()
        var seen = saved ?? [:]
        let new = newTicks(in: text, seen: seen)
        guard saved == nil || !new.isEmpty else { return }
        let today = day(Date())
        for i in new { seen[i] = saved == nil ? "" : today }
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: seen, options: [.sortedKeys]) {
            try? data.write(to: ticksFile, options: .atomic)
        }
    }

    /// Take back today's ticks that were undone, and the reps they counted (see `untaken`).
    private static func noticeUnticks(in text: String) {
        lock.lock()
        let counted = reps()
        var seen = ticks() ?? [:]
        let (keep, forget) = untaken(in: text, ticks: seen, counted: counted, today: day(Date()))
        guard !forget.isEmpty else { lock.unlock(); return }
        if keep != counted { write(keep) }
        for i in forget { seen.removeValue(forKey: i) }
        if let data = try? JSONSerialization.data(withJSONObject: seen, options: [.sortedKeys]) {
            try? data.write(to: ticksFile, options: .atomic)
        }
        lock.unlock()
        // Nothing to ask about a rep that was taken back.
        if let w = waiting, !keep.contains(w.rep) { waiting = nil }
        if keep != counted { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// Record the reps that are due, and ask about the newest one ticked today. Main thread.
    private static func settle(_ text: String? = nil, ask: Bool) {
        guard let text = text ?? readList() else { return }
        lock.lock()
        let counted = reps()
        let due = uncounted(in: text, ticks: ticks() ?? [:], counted: counted, kind: kind(for:))
        if !due.isEmpty { write(counted + due) }
        lock.unlock()
        guard !due.isEmpty else { return }
        NotificationCenter.default.post(name: changed, object: nil)
        if ask, let rep = due.last(where: { $0.day == day(Date()) }) {
            waiting = (rep, 0)
            askWaiting()
        }
    }

    /// Monday of the week `now` is in, as a day.
    static func weekStart(_ now: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        cal.firstWeekday = 2
        return day(cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now)
    }

    static func week(of reps: [Rep], now: Date) -> Week {
        let from = weekStart(now), to = day(now)
        let mine = reps.filter { $0.day >= from && $0.day <= to }
        let n = { (k: Kind) in mine.filter { $0.kind == k }.count }
        return Week(ships: n(.ship), claims: n(.claim), asks: n(.ask), reps: mine)
    }

    /// Monday to now: how many ships, claims and asks, and the items behind them.
    static func thisWeek(now: Date = Date()) -> Week { week(of: reps(), now: now) }

    // ─── Looking at the list ──────────────────────────────────────────────────

    // Main thread only.
    private static var tagging = false
    private static var tried: Set<String> = []          // asked about this launch, came back with nothing
    private static var retryAfter = Date.distantPast
    private static var stamp: Date?
    private static var watcher: Timer?

    /// Watch the list, so a tick made outside Point's window (the notebook, another app) is seen
    /// within half a minute. Call once at launch.
    static func start() {
        guard watcher == nil else { return }
        watcher = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            let now = (try? FileManager.default.attributesOfItem(atPath: LIST_FILE.path))?[.modificationDate] as? Date
            if now != stamp { stamp = now; look() }
            if waiting != nil { askWaiting() }
        }
        look()
    }

    /// Read the list: notice new ticks, count the ones that are reps, tag items that have no kind
    /// yet. Call it on the main thread, as often as you like.
    static func look() {
        guard Missions.on, let text = readList() else { return }
        noticeTicks(in: text)
        noticeUnticks(in: text)
        settle(text, ask: true)
        catchUp(text)
    }

    /// Items on the list with no kind yet, each once.
    static func untagged(in text: String) -> [String] {
        var seen = Set<String>()
        return Missions.items(in: text).map(\.text).filter { kind(for: $0) == nil && seen.insert(Missions.key($0)).inserted }
    }

    /// Tag whatever on the list has no kind yet: one Claude call for the lot, off the main thread.
    private static func catchUp(_ text: String) {
        guard !tagging, Date() >= retryAfter else { return }
        let need = untagged(in: text).filter { !tried.contains(Missions.key($0)) }
        guard !need.isEmpty else { return }
        tagging = true
        let batch = Array(need.prefix(60))
        DispatchQueue.global(qos: .utility).async {
            let got = tag(batch)
            DispatchQueue.main.async {
                tagging = false
                guard let got else { retryAfter = Date().addingTimeInterval(120); return }
                for item in batch where got[Missions.key(item)] == nil { tried.insert(Missions.key(item)) }
                if !got.isEmpty {
                    merge(got)
                    settle(ask: true)   // an item ticked before its tag landed
                    NotificationCenter.default.post(name: changed, object: nil)
                }
                if need.count > batch.count, let text = readList() { catchUp(text) }
            }
        }
    }

    /// The same, now, on the calling thread (not the main one). How many items got a kind; nil if
    /// Claude didn't answer.
    static func tagNow() -> Int? {
        guard Missions.on, let text = readList() else { return 0 }
        let need = Array(untagged(in: text).prefix(60))
        guard !need.isEmpty else { return 0 }
        guard let got = tag(need) else { return nil }
        merge(got)
        let after = { settle(ask: true); NotificationCenter.default.post(name: changed, object: nil) }
        if Thread.isMainThread { after() } else { DispatchQueue.main.sync(execute: after) }
        return got.count
    }

    static func tagPrompt(_ items: [String], examples: [(item: String, kind: Kind)]) -> String {
        let taught = examples.suffix(20).map { "- \($0.item) \u{2192} \($0.kind.rawValue)" }
        let lead = taught.isEmpty ? "" : "\nThe person tagged these themselves. Follow their lead:\n" + taught.joined(separator: "\n") + "\n"
        return """
        Tag each to-do with exactly one word: ship, claim, ask or none.

        The test: once this to-do is done, has the person put something of their own in front of other \
        people who can judge it? If so it is a rep, one of three kinds:
        - ship: their work goes out where other people use it or see it. A release, a launch, a deploy to \
        production, a published post, a talk or demo given, a prototype shown to customers, a proposal or \
        application submitted.
        - claim: they state a bold position, prediction, number or commitment where others can hold them \
        to it. A pitch, a forecast shared, a goal or a date announced.
        - ask: they ask someone to judge their work. A review request, asking for a critique, asking \
        users what is wrong with it.
        - none: everything else. Work nobody else sees yet is none, however hard it is: planning, research, \
        writing, preparing, building, testing, fixing. So are meetings, replies, errands, chores, health \
        and admin.

        The line between them, in pairs:
        - Write the announcement: none. Publish the announcement: ship.
        - Deploy to staging: none. Deploy to production: ship.
        - Prepare the pitch: none. Pitch the plan to the directors: claim.
        - Ask a colleague for a file: none. Ask a colleague to pick holes in the plan: ask.
        - Post a parcel, submit expenses: none. Post the demo, submit the paper: ship.

        Judge each to-do by its own words alone. A to-do whose words say it goes out to other people is \
        a rep; one whose words do not is none.
        \(lead)
        To-dos:
        \(items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        Reply with one line per to-do, exactly like "3: ship". Nothing else.
        """
    }

    /// "3: ship" lines → the items' keys and their kinds. Lines that name no kind are skipped.
    static func parseTagged(_ reply: String, items: [String]) -> [String: Kind] {
        var out: [String: Kind] = [:]
        let re = try! NSRegularExpression(pattern: #"^\s*(\d+)\s*[:.)\-]\s*(.+?)\s*$"#, options: .anchorsMatchLines)
        let ns = reply as NSString
        for m in re.matches(in: reply, range: NSRange(location: 0, length: ns.length)) {
            guard let n = Int(ns.substring(with: m.range(at: 1))), items.indices.contains(n - 1),
                  let kind = Kind(words: ns.substring(with: m.range(at: 2))) else { continue }
            out[Missions.key(items[n - 1])] = kind
        }
        return out
    }

    private static func tag(_ items: [String]) -> [String: Kind]? {
        guard let reply = Agents.quick(tagPrompt(items, examples: examples()), timeout: 45) else { return nil }
        return parseTagged(reply, items: items)
    }

    // ─── The question after a rep ─────────────────────────────────────────────

    // Main thread only. The newest rep Point hasn't asked about yet, and how often it has put the
    // question off (a call, a focus session, Chat open); it gives up after half an hour.
    private static var waiting: (rep: Rep, tries: Int)?
    /// The rep Point last asked about. The first answer that saves a lesson in the half hour after
    /// is taken as the reply, and its lessons name that rep.
    private static var asked: (item: String, at: Date)?

    static func question(for item: String) -> String {
        let short = item.count > 60 ? String(item.prefix(57)).trimmingCharacters(in: .whitespaces) + "\u{2026}" : item
        return "What happened with \u{201C}\(short)\u{201D}, and what did you learn?"
    }

    private static func askWaiting() {
        guard let w = waiting else { return }
        guard Reachout.enabled, w.tries < 60 else { waiting = nil; return }
        if Reachout.shared.say(question(for: w.rep.item)) {
            asked = (w.rep.item, Date())
            waiting = nil
        } else {
            waiting = (w.rep, w.tries + 1)
        }
    }

    // ─── Lessons ──────────────────────────────────────────────────────────────

    // lessons.md: "- 2026-03-09: what was learned (after: the rep it came from)", oldest first.
    static func line(_ l: Lesson) -> String {
        "- \(l.day): \(l.text)" + (l.rep.map { " (after: \($0))" } ?? "")
    }

    static func parseLessons(_ text: String) -> [Lesson] {
        let re = try! NSRegularExpression(pattern: #"^[-*] (\d{4}-\d{2}-\d{2}): (.+?)(?: \(after: (.+)\))?\s*$"#, options: .anchorsMatchLines)
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            Lesson(day: ns.substring(with: m.range(at: 1)), text: ns.substring(with: m.range(at: 2)),
                   rep: m.range(at: 3).location == NSNotFound ? nil : ns.substring(with: m.range(at: 3)))
        }
    }

    /// One line, whatever came in: no line breaks, no brackets from a directive, not too long.
    static func tidy(_ lesson: String) -> String {
        let flat = lesson.replacingOccurrences(of: "⟦", with: "").replacingOccurrences(of: "⟧", with: "")
            .split(whereSeparator: { $0.isNewline || $0 == " " || $0 == "\t" }).joined(separator: " ")
        return flat.count > 240 ? String(flat.prefix(239)) + "\u{2026}" : flat
    }

    /// The saved lessons, newest first.
    static func lessons(limit: Int = 50) -> [Lesson] {
        Array(parseLessons((try? String(contentsOf: lessonsFile, encoding: .utf8)) ?? "").reversed().prefix(limit))
    }

    /// Keep a lesson, with the rep it came from when that is known. False if there was nothing to
    /// save or it was saved today already.
    @discardableResult
    static func addLesson(_ text: String, rep: String? = nil, on date: Date = Date()) -> Bool {
        let words = tidy(text)
        guard !words.isEmpty else { return false }
        let new = Lesson(day: day(date), text: words, rep: rep.map(tidy))
        lock.lock()
        var body = (try? String(contentsOf: lessonsFile, encoding: .utf8)) ?? ""
        let dup = parseLessons(body).contains { $0.day == new.day && Missions.key($0.text) == Missions.key(new.text) }
        if !dup {
            if !body.isEmpty, !body.hasSuffix("\n") { body += "\n" }
            body += line(new) + "\n"
            try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try? Data(body.utf8).write(to: lessonsFile, options: .atomic)
        }
        lock.unlock()
        guard !dup else { return false }
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
        return true
    }

    // ─── Chat ─────────────────────────────────────────────────────────────────

    static func summary(_ w: Week) -> String {
        let n = { (c: Int, word: String) in "\(c) \(word)\(c == 1 ? "" : "s")" }
        return "\(n(w.ships, "ship")), \(n(w.claims, "claim")), \(n(w.asks, "ask"))"
    }

    /// Open items that will be a rep when they are done, top first.
    static func openReps(in text: String) -> [(item: String, kind: Kind)] {
        entries(in: text).filter(\.open).compactMap { e in kind(for: e.text).flatMap { $0.isRep ? (e.text, $0) : nil } }
    }

    /// What Ask Point is told about reps and lessons.
    static func promptSection(now: Date = Date()) -> String {
        guard Missions.on else { return "" }
        let w = thisWeek(now: now)
        var p = "\nReps: they want more exposure to failure, which comes from putting things in front of people who can "
            + "judge them: shipping (ship), making a bold claim (claim), asking for critical feedback (ask). Point counts "
            + "a rep when a to-do of that kind is ticked. This week so far: \(summary(w))"
            + (w.reps.isEmpty ? "." : " (" + w.reps.map { "\($0.kind.rawValue): \($0.item)" }.joined(separator: "; ") + ").") + "\n"
        let open = openReps(in: readList() ?? "").prefix(6)
        if !open.isEmpty {
            p += "Open to-dos that will be a rep when done: " + open.map { "\($0.item) (\($0.kind.rawValue))" }.joined(separator: "; ") + ".\n"
        }
        let recent = lessons(limit: 10)
        if !recent.isEmpty {
            p += "Lessons they saved, newest first:\n" + recent.map(line).joined(separator: "\n") + "\n"
        }
        return p
            + "When they say what they learned from something, save it with a line exactly like "
            + "⟦lesson: their words, kept short⟧. Use their words; never make one up. "
            + "When they ask for a weekly review, give the week's reps, then group the lessons that repeat, name the "
            + "pattern each group shows as a problem, and suggest one different thing to try for it. "
            + "If they say a to-do is or isn't a rep, add a line exactly like ⟦rep: words from the item = ship⟧ "
            + "(ship, claim, ask or none).\n"
    }

    struct Directives: Equatable {
        var lessons: [String] = []
        var kinds: [(item: String, kind: String)] = []
        static func == (a: Directives, b: Directives) -> Bool {
            a.lessons == b.lessons && a.kinds.map { "\($0.item)=\($0.kind)" } == b.kinds.map { "\($0.item)=\($0.kind)" }
        }
    }

    /// ⟦lesson: …⟧ and ⟦rep: words from the item = kind⟧ lines in an answer.
    static func directives(_ answer: String) -> Directives {
        guard answer.contains("⟦") else { return Directives() }
        let ns = answer as NSString
        let all = NSRange(location: 0, length: ns.length)
        let lesson = try! NSRegularExpression(pattern: #"⟦\s*lesson\s*:\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let rep = try! NSRegularExpression(pattern: #"⟦\s*rep\s*:\s*([^=⟧]+?)\s*=\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        return Directives(lessons: lesson.matches(in: answer, range: all).map { ns.substring(with: $0.range(at: 1)) },
                          kinds: rep.matches(in: answer, range: all).map { (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2))) })
    }

    /// Carries those out. Returns the items a ⟦rep: …⟧ line named that aren't on the list, or
    /// whose kind made no sense. Main thread.
    static func apply(_ d: Directives) -> [String] {
        guard Missions.on else { return [] }
        let from = asked.flatMap { Date().timeIntervalSince($0.at) < 1800 ? $0.item : nil }
        for l in d.lessons { addLesson(l, rep: from) }
        if !d.lessons.isEmpty { asked = nil }
        var missed: [String] = []
        for k in d.kinds {
            guard let kind = Kind(words: k.kind), correct(k.item, to: kind) else { missed.append(k.item); continue }
        }
        return missed
    }

    // ─── The morning line, and the agent socket ───────────────────────────────

    /// Something to add to the morning line's situation when the week has no rep yet; nil otherwise.
    static func morningLine(now: Date = Date()) -> String? {
        guard Missions.on, thisWeek(now: now).reps.isEmpty else { return nil }
        var s = " They want to put more of their work in front of people who can judge it, and have not shipped anything, "
            + "made a bold claim or asked for critical feedback yet this week. You may ask what they could put in front of someone today."
        if let next = openReps(in: readList() ?? "").first { s += " One on their list that would count: \(next.item)." }
        return s
    }

    /// For the agent socket: the week, each item's kind, and the recent lessons.
    static func status() -> [String: Any] {
        let text = readList() ?? ""
        let w = thisWeek()
        return [
            "ok": true, "on": Missions.on,
            "week": ["since": weekStart(), "ships": w.ships, "claims": w.claims, "asks": w.asks,
                     "reps": w.reps.map { ["day": $0.day, "item": $0.item, "kind": $0.kind.rawValue] }] as [String: Any],
            "items": entries(in: text).map { ["text": $0.text, "open": $0.open, "ticked": $0.ticked, "day": $0.page,
                                              "kind": kind(for: $0.text)?.rawValue ?? ""] as [String: Any] },
            "untagged": untagged(in: text).count,
            "lessons": lessons(limit: 10).map { ["day": $0.day, "text": $0.text, "rep": $0.rep ?? ""] },
        ]
    }
}
