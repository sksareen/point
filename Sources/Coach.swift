// The to-do coach: for each open to-do, the smallest first move, the steps it breaks into, and
// how long it has sat on the list. Today shows the first move under Next up, and the to-do that
// has sat longest, so a big or stuck item turns into something you can start.
//
// Built on Valinor's loop: an item that stalls gets "make it smaller" (the smallest possible
// first move), and each step is judged as one you do or one Claude can do (no send, no going
// somewhere, no deciding in person).
//
// Claude writes the advice, a batch at a time, off the main thread, and it is kept in coach.json
// by the item's words, with the day each item was first seen. list.md is never rewritten here
// except by the two buttons: Break down (adds the steps under today) and Drop.

import Foundation

enum Coach {
    struct Advice: Equatable, Codable {
        var first: String            // the smallest first move, ten minutes or less
        var steps: [String]          // two to four steps that finish it
        var claude: Bool             // Claude could do the first move on its own
        var note: String             // one plain line: why it may be stuck, or what to decide
    }

    /// New advice landed: redraw what shows it.
    static let changed = Notification.Name("PointCoachChanged")
    /// An item open this many days, or more, is called out on Today.
    static let staleDays = 3

    private static var file: URL { POINT_DIR.appendingPathComponent("coach.json") }

    private struct Store: Codable {
        var seen: [String: String] = [:]      // item key → "yyyy-MM-dd" first seen open
        var advice: [String: Advice] = [:]    // item key → advice
    }

    private static let lock = NSLock()
    private static var loaded: Store?

    private static func withStore<T>(_ work: (inout Store) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if loaded == nil {
            loaded = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Store.self, from: $0) } ?? Store()
        }
        return work(&loaded!)
    }

    private static func save() {
        let data = withStore { s -> Data? in
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try? e.encode(s)
        }
        try? data?.write(to: file, options: .atomic)
    }

    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    // ─── Ages ────────────────────────────────────────────────────────────────

    /// Whole days each open item has been on the list, by item key. An item is as old as the
    /// earlier of the day it was first seen open and the day it sits under, so carrying it over
    /// to today does not make it new. Records first sightings. Any thread.
    static func ages(of items: [Missions.Item], now: Date = Date()) -> [String: Int] {
        let today = ListPlan.heading(for: now)
        var wrote = false
        let out: [String: Int] = withStore { s in
            var out: [String: Int] = [:]
            for item in items where item.open {
                let k = Missions.key(item.text)
                let section = day(item.section) != nil ? item.section : today
                let first = min(s.seen[k] ?? section, section)
                if s.seen[k] != first { s.seen[k] = first; wrote = true }
                let days = day(first).map { Calendar.current.dateComponents([.day], from: $0, to: day(today) ?? now).day ?? 0 } ?? 0
                out[k] = max(0, days)
            }
            return out
        }
        if wrote { save() }
        return out
    }

    static func advice(for item: String) -> Advice? { withStore { $0.advice[Missions.key(item)] } }

    // ─── Asking Claude ───────────────────────────────────────────────────────

    // Main thread only.
    private static var asking = false
    private static var tried: Set<String> = []
    private static var retryAfter = Date.distantPast

    /// Get advice for open items that have none: one Claude call for up to 12 of them, the ones
    /// given first. Call it on the main thread, as often as you like.
    static func catchUp(_ items: [String]) {
        guard !asking, Date() >= retryAfter else { return }
        var seen = Set<String>()
        let need = items.filter { advice(for: $0) == nil && !tried.contains(Missions.key($0)) && seen.insert(Missions.key($0)).inserted }
        guard !need.isEmpty else { return }
        asking = true
        let batch = Array(need.prefix(12))
        DispatchQueue.global(qos: .utility).async {
            let got = Agents.quick(prompt(batch), model: "sonnet", timeout: 90).map { parse($0, items: batch) }
            DispatchQueue.main.async {
                asking = false
                guard let got else { retryAfter = Date().addingTimeInterval(120); return }
                for item in batch where got[Missions.key(item)] == nil { tried.insert(Missions.key(item)) }
                if !got.isEmpty {
                    withStore { $0.advice.merge(got) { _, n in n } }
                    save()
                    NotificationCenter.default.post(name: changed, object: nil)
                }
                if need.count > batch.count { catchUp(need) }
            }
        }
    }

    /// Forget an item's advice so it is asked again (after the item was broken down, say).
    static func forget(_ item: String) {
        withStore { _ = $0.advice.removeValue(forKey: Missions.key(item)) }
        save()
    }

    static func prompt(_ items: [String]) -> String {
        let missions = Missions.all().map { "- \($0.name): \($0.about)" }.joined(separator: "\n")
        let list = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return """
        You coach one person through their to-do list. For each to-do below, give:
        - first: the smallest concrete first move, doable in ten minutes or less. Start with a verb. \
        Name the exact thing (who to message, what to search, which file to open). Under 12 words.
        - steps: two to four short steps that would finish the to-do, in order, each under 10 words, \
        each doable in one sitting with a clear end you could show. The first step is the first move. \
        Prefer the smallest real move that creates momentum. For a to-do already small enough to do \
        in one sitting, give one step.
        - claude: true if an AI assistant with a browser and a code editor could do the first move \
        on its own (drafting, looking up, listing, summarizing, writing code). False if it needs \
        the person (sending, paying, deciding, going somewhere, talking to someone).
        - note: one plain sentence, under 14 words: why this kind of to-do tends to sit, or the \
        decision hiding inside it. No pep talk, no "you've got this".
        Write plainly, like a friend who is good at this. No stock phrases.

        Their missions, for context:
        \(missions.isEmpty ? "(none written)" : missions)

        To-dos:
        \(list)

        Answer with only a JSON array, one object per to-do, in the same order:
        [{"n": 1, "first": "...", "steps": ["...", "..."], "claude": false, "note": "..."}]
        """
    }

    /// The reply's advice by item key. Items it skipped or garbled are left out.
    static func parse(_ reply: String, items: [String]) -> [String: Advice] {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let rows = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [[String: Any]]
        else { return [:] }
        var out: [String: Advice] = [:]
        for (i, row) in rows.enumerated() {
            let n = (row["n"] as? Int).map { $0 - 1 } ?? i
            guard items.indices.contains(n),
                  let first = (row["first"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty
            else { continue }
            let steps = ((row["steps"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.prefix(4)
            out[Missions.key(items[n])] = Advice(first: first, steps: Array(steps), claude: row["claude"] as? Bool ?? false,
                                                 note: (row["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return out
    }

    // ─── The buttons ─────────────────────────────────────────────────────────

    /// Add the item's steps to today's list, each under the item's own label. The item stays: it
    /// is the goal, and it gets ticked when the steps are done. Main thread.
    static func breakDown(_ item: String) {
        guard let a = advice(for: item), !a.steps.isEmpty, let text = ListPlan.readForEdit() else { return }
        let label = Missions.label(for: item)
        let have = Set(Missions.items(in: text).filter(\.open).map { Missions.key($0.text) })
        let steps = a.steps.filter { !have.contains(Missions.key($0)) && Missions.key($0) != Missions.key(item) }
        guard !steps.isEmpty else { return }
        let (out, _) = ListEdit.apply(steps.map { ListEdit.Change(kind: .add, item: $0) }, to: text,
                                      today: ListPlan.heading(for: Date()))
        guard out != text else { return }
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) } catch { return }
        if let label { for s in steps { Missions.set(s, to: label) } }
        // A step reads as new today; the goal keeps its age.
        StickyNoteController.shared.listChanged()
        HubModel.shared.refresh()
    }

    /// Cross the item off without doing it. Main thread.
    static func drop(_ item: String) {
        guard let text = ListPlan.readForEdit() else { return }
        let (out, missed) = ListEdit.apply([ListEdit.Change(kind: .drop, item: item)], to: text,
                                           today: ListPlan.heading(for: Date()))
        guard missed.isEmpty, out != text else { return }
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) } catch { return }
        StickyNoteController.shared.listChanged()
        HubModel.shared.refresh()
    }
}
