// Time per mission: how much of what was in front of you went to each mission, to Maintenance,
// and to the rest. It reads the activity log (Seen.swift), so it only runs when that log and its
// window-titles switch are both on and missions.md exists. Otherwise nothing here reads a title
// or sends one anywhere.
//
// Each distinct thing (an app and what its window showed, tidied) is sorted once under the same
// labels as the to-dos, by Claude, a batch at a time, off the main thread. The answers are kept
// in mission-activity.json. A rule you set by hand ("this app is Maintenance", "that page is the
// marathon") wins over the sorting, sticks, and goes along with the next batch as an example;
// those are in mission-activity-rules.json. Time inside a focus session counts to its task's
// label, whatever was in front.

import AppKit

enum MissionTime {
    /// Misc and whatever has no label yet, shown as one.
    static let other = "Other"
    /// Labels or rules changed: redraw what shows the totals.
    static let changed = Notification.Name("PointMissionTimeChanged")
    private static var labelsFile: URL { POINT_DIR.appendingPathComponent("mission-activity.json") }
    private static var rulesFile: URL { POINT_DIR.appendingPathComponent("mission-activity-rules.json") }
    /// A thing needs this many seconds in the last week before it is worth sorting.
    static let worthSorting = 60

    static var on: Bool { StayLog.enabled && StayLog.titlesOn && Missions.on }

    // ─── Things ───────────────────────────────────────────────────────────────

    /// One thing you can be on: an app, and what its window showed.
    struct Thing: Equatable {
        let app: String     // "Claude Code" for a chat's project, whichever app it was in
        let title: String   // tidied; empty when the stay had none
        var key: String { title.isEmpty ? Missions.key(app) : Missions.key(app) + " | " + Missions.key(title) }
        /// As the person and Claude see it.
        var name: String { title.isEmpty ? app : "\(app): \(title)" }

        init(app: String, title: String) { self.app = app; self.title = title }
        init(_ stay: Stay) {
            if let what = stay.what, what.hasPrefix(FrontWindow.chatPrefix) {
                app = "Claude Code"
                title = String(what.dropFirst(FrontWindow.chatPrefix.count))
            } else {
                app = stay.app
                title = MissionTime.clean(stay.what, app: stay.app)
            }
        }
    }

    // What makes two titles the same thing: taken out before they are compared.
    private static let noise: [NSRegularExpression] = [
        #"^(?:[\p{So}\x{2022}*]\s*)+"#,                                            // a leading dot, star or spinner
        #"\(\d{1,3}(?:,\d{3})*\+?\)\s*"#,                                          // unread counts: (3), (1,204)
        #"\s[\x{2014}\x{2013}-]\sEdited\b"#,                                       // " — Edited"
        #"\s-\s(?:Audio playing|Audio muted|Camera recording|Microphone recording|Camera and microphone recording|High memory usage - [\d.,]+ [KMG]B)(?=\s-\s|$)"#,
        // The browser's own name at the end, and a profile's name after it.
        #"\s[\x{2014}\x{2013}-]\s(?:Google Chrome|Chromium|Brave|Brave Browser|Mozilla Firefox|Firefox|Microsoft Edge|Safari|Arc|Opera|Vivaldi|Orion|DuckDuckGo)(?:\s[\x{2014}\x{2013}-]\s[^\x{2014}\x{2013}-]*)?$"#,
        #"\s[\x{2014}\x{2013}-]\s\S+@\S+\.\w+"#,                                   // " - someone@example.com"
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }
    private static let memoLock = NSLock()
    private static var memo: [String: String] = [:]

    /// A window title without what changes from minute to minute or says nothing: unread counts,
    /// edited marks, spinners, the browser's name, and the app's own name when it is given. "" for nil.
    static func clean(_ title: String?, app: String = "") -> String {
        guard let title, !title.isEmpty else { return "" }
        let asked = app.isEmpty ? title : app + "\u{1}" + title
        memoLock.lock()
        if let hit = memo[asked] { memoLock.unlock(); return hit }
        memoLock.unlock()
        var s = title.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).joined(separator: " ")
        let strip = { (re: NSRegularExpression) in
            s = re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
        }
        noise.forEach(strip)
        if !app.isEmpty {
            // "Notes - AppName 1.2": the app's name at the end, with or without its version.
            let own = #"\s[\x{2014}\x{2013}-]\s"# + NSRegularExpression.escapedPattern(for: app) + #"(?:\s[\d.]+)?$"#
            if let re = try? NSRegularExpression(pattern: own, options: .caseInsensitive) { strip(re) }
        }
        s = String(s.trimmingCharacters(in: .whitespaces).prefix(90))
        if s.caseInsensitiveCompare(app) == .orderedSame { s = "" }   // a title that is just the app's name
        memoLock.lock()
        if memo.count > 4000 { memo.removeAll() }
        memo[asked] = s
        memoLock.unlock()
        return s
    }

    // ─── Labels and rules ─────────────────────────────────────────────────────

    /// Set by hand: a whole app (no title) or one thing.
    struct Rule: Equatable {
        let app: String, title: String, label: String
        var thing: Thing { Thing(app: app, title: title) }
        /// As a line in the sorting prompt.
        var line: String { "- \(title.isEmpty ? "\(app) (whatever its window shows)" : thing.name) \u{2192} \(label)" }
    }

    private static let lock = NSLock()
    private static var sortedLoaded: [String: String]?
    private static var rulesLoaded: [Rule]?

    private static func withSorted<T>(_ work: (inout [String: String]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if sortedLoaded == nil {
            sortedLoaded = (try? Data(contentsOf: labelsFile))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        }
        return work(&sortedLoaded!)
    }

    private static func keep(_ new: [String: String]) {
        guard !new.isEmpty else { return }
        let data = withSorted { d -> Data? in
            d.merge(new) { _, n in n }
            return try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
        }
        try? data?.write(to: labelsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: labelsFile.path)
    }

    static func rules() -> [Rule] {
        lock.lock(); defer { lock.unlock() }
        if rulesLoaded == nil {
            let raw = (try? Data(contentsOf: rulesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
            rulesLoaded = raw.compactMap { r in
                guard let app = r["app"], let label = r["label"] else { return nil }
                return Rule(app: app, title: r["title"] ?? "", label: label)
            }
        }
        return rulesLoaded!
    }

    private static func save(_ rules: [Rule]) {
        lock.lock()
        rulesLoaded = rules
        lock.unlock()
        let raw = rules.map { $0.title.isEmpty ? ["app": $0.app, "label": $0.label] : ["app": $0.app, "title": $0.title, "label": $0.label] }
        if let data = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: rulesFile, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: rulesFile.path)
        }
    }

    /// The labels as they stand: your rule for the thing, then your rule for its app, then what
    /// Claude said. A label that no longer exists counts as none.
    struct Labels {
        let names: [String]
        let rules: [String: String]
        let sorted: [String: String]

        func label(_ thing: Thing) -> String? {
            guard let raw = rules[thing.key] ?? rules[Missions.key(thing.app)] ?? sorted[thing.key] else { return nil }
            return names.first { $0.caseInsensitiveCompare(raw) == .orderedSame }
        }
    }

    static func labels(names: [String]? = nil) -> Labels {
        var byKey: [String: String] = [:]
        for r in rules() { byKey[r.thing.key] = r.label }
        return Labels(names: names ?? Missions.labelNames(), rules: byKey, sorted: withSorted { $0 })
    }

    private static func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// A rule for a whole app (empty title) or one thing. "auto" as the label takes the rule away.
    /// False if the label names none.
    @discardableResult
    static func setRule(app: String, title: String, to label: String) -> Bool {
        let thing = Thing(app: app, title: title)
        var all = rules().filter { $0.thing.key != thing.key }
        if let name = Missions.resolve(label) { all.append(Rule(app: app, title: title, label: name)) }
        else if !["auto", "none", "unset"].contains(bare(label)) { return false }
        save(all)
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
        return true
    }

    /// The same, from words: an app's name ("Mail"), a thing as its name is shown, or part of
    /// one. False if nothing in front in the last two weeks goes by those words.
    @discardableResult
    static func setRule(_ words: String, to label: String) -> Bool {
        let want = bare(words)
        guard !want.isEmpty else { return false }
        let seen = things(days: 14)
        if let app = seen.first(where: { bare($0.thing.app) == want })?.thing.app {
            return setRule(app: app, title: "", to: label)
        }
        let hit = seen.first { bare($0.thing.name) == want || (!$0.thing.title.isEmpty && bare($0.thing.title) == want) }
            ?? (want.count >= 3 ? seen.first { bare($0.thing.name).contains(want) } : nil)   // `seen` is most time first
        guard let thing = hit?.thing else { return false }
        return setRule(app: thing.app, title: thing.title, to: label)
    }

    // ─── Totals ───────────────────────────────────────────────────────────────

    struct Row: Equatable {
        let name: String
        let seconds: Int
        var thing: Thing? = nil   // for a row of `mostlyOther`: the thing itself, so a rule can be set for it
    }
    struct Totals: Equatable {
        var rows: [Row] = []          // the missions in their order, Maintenance, then Other
        var mostlyOther: [Row] = []   // the biggest things inside Other with no label yet (not Misc)
        var total = 0
        var untitled = 0              // seconds under Other that had no window title to go by
    }
    /// A focus session whose task has a label.
    struct Session: Equatable { let start: Int, end: Int, label: String }

    /// The pure part: stays, already cut to the period, and what each thing is labelled → seconds
    /// per label. `names` are the labels in order, Misc among them.
    static func totals(_ stays: [Stay], sessions: [Session] = [], names: [String], top: Int = 3,
                       label: (Thing) -> String?) -> Totals {
        var by: [String: Int] = [:]
        var loose: [String: Row] = [:]
        var known: [String: String?] = [:]
        var out = Totals()
        for stay in stays where stay.seconds > 0 {
            out.total += stay.seconds
            var rest = stay.seconds
            for s in sessions {
                let overlap = min(min(stay.end, s.end) - max(stay.start, s.start), rest)
                guard overlap > 0 else { continue }
                by[s.label, default: 0] += overlap
                rest -= overlap
            }
            guard rest > 0 else { continue }
            let thing = Thing(stay)
            let key = thing.key
            if known[key] == nil { known[key] = .some(label(thing)) }
            let l = known[key] ?? nil
            if let l, l != Missions.misc {
                by[l, default: 0] += rest
            } else {
                by[other, default: 0] += rest
                // Misc is an answer: only what has no label at all waits to be sorted.
                if l == nil { loose[key] = Row(name: thing.name, seconds: (loose[key]?.seconds ?? 0) + rest, thing: thing) }
                if stay.what == nil { out.untitled += rest }
            }
        }
        out.rows = (names.filter { $0 != Missions.misc } + [other]).map { Row(name: $0, seconds: by[$0] ?? 0) }
        out.mostlyOther = loose.values.sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }.prefix(top).map { $0 }
        return out
    }

    /// In front, but not something you were doing: the lock screen and the screen saver.
    private static let nobody: Set<String> = ["loginwindow", "ScreenSaverEngine"]

    /// The log from `since` on, without those.
    private static func stays(since: Int) -> [Stay] {
        StayLog.load(since: since).filter { !nobody.contains($0.app) }
    }

    /// Where a period starts: today's midnight for one day, otherwise that many days back.
    static func start(days: Int) -> Int {
        days <= 1 ? Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
                  : Int(Date().timeIntervalSince1970) - days * 86400
    }

    /// Monday 00:00 local time of the week `now` is in, in seconds since 1970: the week Reps counts.
    static func weekStart(_ now: Date = Date()) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        cal.firstWeekday = 2
        return Int((cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)).timeIntervalSince1970)
    }

    /// Focus sessions that reach into the period and whose task sits under a mission or Maintenance.
    static func sessions(since: Int, names: [String]) -> [Session] {
        let live = Thread.isMainThread ? FocusSession.shared.current : DispatchQueue.main.sync { FocusSession.shared.current }
        return sessions(since: since, names: names, live: live)
    }

    /// The same, with the running session handed in by a caller that read it on the main thread.
    static func sessions(since: Int, names: [String], live: (task: String, start: Int)?) -> [Session] {
        var out: [Session] = []
        for s in FocusSession.sessions(last: 300) {
            guard let start = (s["start"] as? NSNumber)?.intValue, let end = (s["end"] as? NSNumber)?.intValue, end > since,
                  let task = s["task"] as? String, let label = Missions.label(for: task, names: names), label != Missions.misc else { continue }
            out.append(Session(start: start, end: end, label: label))
        }
        if let live, let label = Missions.label(for: live.task, names: names), label != Missions.misc {
            out.append(Session(start: live.start, end: Int(Date().timeIntervalSince1970), label: label))
        }
        return out
    }

    /// Today (one day) or the last `days` days. Nil unless the log, its titles and missions are all on.
    static func totals(days: Int, top: Int = 3) -> Totals? {
        guard on else { return nil }
        let names = Missions.labelNames()
        let since = start(days: days)
        let sorter = labels(names: names)
        return totals(stays(since: since), sessions: sessions(since: since, names: names), names: names, top: top,
                      label: sorter.label)
    }

    /// Several periods from one read of the log, each from one of `starts` (seconds since 1970)
    /// to now, in the order given. `live` is the running focus session, read on the main thread
    /// by the caller, so this is safe on any thread. It doesn't look at `on`: the caller does.
    static func totals(since starts: [Int], names: [String], live: (task: String, start: Int)?, top: Int = 3) -> [Totals] {
        guard let first = starts.min() else { return [] }
        let all = stays(since: first)
        let focus = sessions(since: first, names: names, live: live)
        let sorter = labels(names: names)
        return starts.map { since in
            // Cut to the later start the way the log does when it is read from there.
            let part = since == first ? all : all.filter { $0.end >= since }.map { stay in
                var stay = stay
                stay.start = max(stay.start, since)
                return stay
            }
            return totals(part, sessions: focus, names: names, top: top, label: sorter.label)
        }
    }

    /// Everything that was in front in the period, most time first, with the label it has.
    static func things(days: Int) -> [(thing: Thing, seconds: Int, label: String?)] {
        var by: [String: (thing: Thing, seconds: Int)] = [:]
        for stay in stays(since: start(days: days)) where stay.seconds > 0 {
            let thing = Thing(stay)
            by[thing.key] = (by[thing.key]?.thing ?? thing, (by[thing.key]?.seconds ?? 0) + stay.seconds)
        }
        let sorter = labels()
        return by.values.sorted { ($0.seconds, $1.thing.name) > ($1.seconds, $0.thing.name) }
            .map { ($0.thing, $0.seconds, sorter.label($0.thing)) }
    }

    /// 3725 → "1:02".
    static func clock(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    // ─── Sorting ──────────────────────────────────────────────────────────────

    // Main thread only.
    private static var lastLook = Date.distantPast      // by stayEnded
    private static var lastCheck = Date.distantPast     // by catchUp
    private static var sorting = false
    private static var tried: Set<String> = []          // asked about this launch, came back with nothing
    private static var retryAfter = Date.distantPast

    /// Things from the last week with enough time on them and no label yet, most time first.
    static func unsorted() -> [Thing] {
        things(days: 7).filter { $0.label == nil && $0.seconds >= worthSorting }.map(\.thing)
    }

    private static func sort(_ batch: [Thing], missions: [Missions.Mission]) -> [String: String]? {
        guard let got = Missions.sortActivity(batch.map(\.name), taught: rules().map(\.line), missions: missions) else { return nil }
        var out: [String: String] = [:]
        for (i, label) in got { out[batch[i].key] = label }
        return out
    }

    /// A stay just ended (main thread). Every ten minutes or so, sort what is new, so the totals
    /// are ready before anyone asks for them.
    static func stayEnded() {
        guard Date().timeIntervalSince(lastLook) > 600 else { return }
        lastLook = Date()
        catchUp()
    }

    /// Sort whatever has no label yet: one Claude call for up to 60 things, off the main thread.
    /// `changed` is posted when labels land. Call it on the main thread, as often as you like:
    /// it looks at most once every 45 seconds, unless `again` (more was waiting than one call takes).
    static func catchUp(again: Bool = false) {
        guard !sorting, Date() >= retryAfter, again || Date().timeIntervalSince(lastCheck) > 45, on else { return }
        lastCheck = Date()
        let missions = Missions.all()
        sorting = true
        let skip = tried
        DispatchQueue.global(qos: .utility).async {
            let need = unsorted().filter { !skip.contains($0.key) }
            let batch = Array(need.prefix(60))
            let got = batch.isEmpty ? [:] : sort(batch, missions: missions)
            DispatchQueue.main.async {
                sorting = false
                guard let got else { retryAfter = Date().addingTimeInterval(120); return }
                for thing in batch where got[thing.key] == nil { tried.insert(thing.key) }
                if !got.isEmpty {
                    keep(got)
                    NotificationCenter.default.post(name: changed, object: nil)
                }
                if need.count > batch.count { catchUp(again: true) }
            }
        }
    }

    /// The same, now, on the calling thread (not the main one). How many things got a label; nil if Claude didn't answer.
    static func sortNow() -> Int? {
        guard on else { return 0 }
        var count = 0
        for _ in 0..<4 {   // a few batches at most
            let batch = Array(unsorted().prefix(60))
            guard !batch.isEmpty else { break }
            guard let got = sort(batch, missions: Missions.all()) else { return count > 0 ? count : nil }
            keep(got)
            count += got.count
            if got.count < batch.count { break }   // the rest came back with nothing; asking again won't help
        }
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
        return count
    }

    // ─── Chat ─────────────────────────────────────────────────────────────────

    /// What Ask Point is told about where the time went: today and the last 7 days, in a few lines.
    static func promptSection() -> String {
        guard on, let today = totals(days: 1), let week = totals(days: 7), week.total > 0 else { return "" }
        DispatchQueue.main.async { catchUp() }
        let line = { (t: Totals) in t.rows.map { "\($0.name) \(clock($0.seconds))" }.joined(separator: ", ") }
        var p = "\nWhere their time at this Mac went, in hours:minutes, from the app and window that was in front, sorted "
            + "under the same labels as the to-dos. \(other) is what serves no mission plus what isn't sorted yet. "
            + "Time away from the keyboard isn't counted.\n"
            + "- Today: \(line(today))\n- Last 7 days: \(line(week))\n"
        if !today.mostlyOther.isEmpty {
            p += "- Biggest not sorted yet today: " + today.mostlyOther.map { "\($0.name) (\(clock($0.seconds)))" }.joined(separator: "; ") + "\n"
        }
        if week.untitled * 4 > week.total {
            p += "- \(clock(today.untitled)) of today and \(clock(week.untitled)) of the 7 days were logged with no window title "
                + "(titles were off then), so that time is under \(other). Say so when you give the numbers.\n"
        }
        return p + "Use these when they ask where their time went. If they say where an app or one of those things belongs, "
            + "add a line exactly like ⟦time: the app or the thing = Label⟧.\n"
    }

    /// ⟦time: the app or the thing = Label⟧ lines in an answer.
    static func directives(_ answer: String) -> [(thing: String, label: String)] {
        guard answer.contains("⟦") else { return [] }
        let re = try! NSRegularExpression(pattern: #"⟦\s*time\s*:\s*([^=⟧]+?)\s*=\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let ns = answer as NSString
        return re.matches(in: answer, range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)))
        }
    }

    /// Carries those out. Returns the ones that named nothing that was in front, or no label.
    static func apply(_ moves: [(thing: String, label: String)]) -> [String] {
        moves.filter { !setRule($0.thing, to: $0.label) }.map(\.thing)
    }
}
