// What the Today and Week views show, gathered in one place. The views draw a HubData and call
// HubActions, and touch nothing else, so each can be drawn from made-up data (HubData.samples)
// without the app running: `Point --render-panels=<folder>` (PanelPreview.swift).
//
// HubModel reads the real thing: missions and the list (Missions.swift), where the time went
// (MissionTime.swift), the timer and focus session (Countdown.swift, Focus.swift), the Claude Code
// chats (CodeChats.swift), and the week's reps and lessons (Reps.swift).

import SwiftUI

struct HubData: Equatable {
    /// One mission, in the order they are written in missions.md.
    struct Mission: Equatable, Identifiable {
        var name: String
        var index: Int            // its place among the missions: picks its colour (HubData.color)
        var today = 0             // seconds it was in front today
        var week = 0              // seconds since Monday
        var open = 0              // open to-dos under it
        var id: String { name }
    }

    /// What is running now: a focus session, or a plain timer.
    struct Now: Equatable {
        var task = ""             // the focus session's task; "" when it has none
        var mission: String?      // the label that task sits under, if any
        var missionIndex: Int?    // that mission's place, for its colour; nil for Maintenance, Misc or no label
        var ends: Date?           // when the timer runs out; nil for a stopwatch
        var began: Date?          // when a stopwatch started; nil for a timer
        var focusing = true       // false: a timer or stopwatch with no focus session behind it
    }

    /// What to start when nothing is running: the first of the list's next-up order. While the
    /// list shows one label alone, the first open to-do under that label.
    struct Next: Equatable {
        var task: String
        var mission: String?
        var missionIndex: Int?
        var days = 0              // how long it has been open on the list (Coach.swift)
        var first: String?        // the coach's smallest first move, once it has one
        var steps = 0             // how many steps the coach broke it into: Break down shows from 2
    }

    /// The open to-do that has sat longest, when it has sat Coach.staleDays or more and isn't Next.
    struct Stale: Equatable {
        var task: String
        var days: Int
        var first: String?
        var note: String?
        var steps = 0
    }

    /// Something that was in front and has no label yet, by Claude or by hand.
    struct Thing: Equatable, Identifiable {
        var app: String
        var title = ""            // "" for a whole app
        var seconds: Int
        var id: String { app + "\n" + title }
        var name: String { title.isEmpty ? app : app + " \u{00B7} " + title }
    }

    struct Lesson: Equatable, Identifiable {
        var day: String           // "2026-03-02"
        var text: String
        var id: String { day + "\n" + text }
    }

    var missionsOn = false        // missions.md has missions; with none, Today is just the list
    var timeOn = false            // time per mission is being counted (the app log, its titles and missions are all on)
    var missions: [Mission] = []
    var maintenanceToday = 0, otherToday = 0, totalToday = 0     // seconds; Other, shown as Misc, is Misc plus what isn't sorted yet
    var maintenanceWeek = 0, otherWeek = 0, totalWeek = 0        // since Monday
    var now: Now?
    var next: Next?
    var stale: Stale?
    var waiting = 0               // Claude Code chats waiting for you
    var working = 0               // and still working
    var ships = 0, claims = 0, asks = 0   // this week's reps, Monday to now
    var lessons: [Lesson] = []    // newest first, at most 20
    var unassigned: [Thing] = []  // this week's biggest things not sorted yet, most time first, at most 6
    var labels: [String] = []     // what a thing can be assigned to: the missions, then Maintenance and Misc
    var filter: String?           // the label Today's list is showing alone, if any

    /// A mission's colour by its place, readable on the window's tint. Nil for no place.
    static func color(_ index: Int?) -> Color? {
        index.map { Color(nsColor: Missions.color(at: $0, onLight: StickyNoteController.onLight)) }
    }

    /// 3725 → "1:02"; under a minute → "0:00".
    static func clock(_ seconds: Int) -> String { "\(seconds / 3600):" + String(format: "%02d", seconds % 3600 / 60) }

    /// A timer's time left in whole minutes, rounded up: "25 min left", then "40 s left" in the
    /// last minute. Mission times read h:mm, so a countdown never looks like one of them.
    static func left(_ seconds: TimeInterval) -> String {
        // A tick lands a hair to either side of the whole second. Even that out before rounding up.
        let s = (seconds * 20).rounded() / 20
        if s >= 60 { return "\(Int((s / 60).rounded(.up))) min left" }
        return s > 0 ? "\(Int(s.rounded(.up))) s left" : timesUp
    }
    static let timesUp = "time's up"

    /// How long a stopwatch has run, the same way but rounded down: "12 min", "40 s".
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, (seconds * 20).rounded() / 20)
        return s >= 60 ? "\(Int(s / 60)) min" : "\(Int(s)) s"
    }
}

// ─── What the views can do ───────────────────────────────────────────────────

/// Each is safe to call on the main thread at any time, and does nothing when it doesn't apply.
enum HubActions {
    /// Show only this label's to-dos on Today's list; the same name again shows everything.
    static func filter(_ label: String) {
        StickyNoteController.missionFilter = StickyNoteController.missionFilter == label ? nil : label
        HubModel.shared.refresh()
    }
    /// Start a focus session on a to-do from the list.
    static func start(_ task: String, minutes: Int = 25) {
        FocusSession.shared.start(label: task, minutes: minutes, fromList: true)
        HubModel.shared.refresh()
    }
    /// The running session is finished: end it and tick its to-do.
    static func done() {
        FocusSession.shared.done()
        StickyNoteController.shared.listChanged()   // the tick shows now, and the next click isn't refused
        HubModel.shared.refresh()
    }
    /// Give the running timer more time, keeping the session going.
    static func addTime(minutes: Int = 10) {
        // The timer tells its focus session before it says it changed (Countdown.extend), so the
        // session and its record carry on to the new end. A stopwatch has no end to move.
        guard Countdown.shared.extend(seconds: minutes * 60) else { return }
        HubModel.shared.refresh()
    }
    /// Stop the timer without ticking anything.
    static func stop() {
        Countdown.shared.cancel()
        HubModel.shared.refresh()
    }
    /// Add the coach's steps for this to-do to today's list.
    static func breakDown(_ task: String) { Coach.breakDown(task) }
    /// Cross this to-do off without doing it.
    static func drop(_ task: String) { Coach.drop(task) }
    /// Open the list of Claude Code chats.
    static func openChats() { StickyNoteController.shared.show(.status) }
    /// From now on this thing's time counts under `label` (a mission, Maintenance or Misc).
    static func assign(_ thing: HubData.Thing, to label: String) {
        _ = MissionTime.setRule(app: thing.app, title: thing.title, to: label)
        HubModel.shared.refresh()
    }
}

// ─── The real data ───────────────────────────────────────────────────────────

final class HubModel: ObservableObject {
    static let shared = HubModel()
    /// Posted on the main thread after `data` changed: the window lays its panels out again.
    static let changed = Notification.Name("PointHubDataChanged")

    @Published private(set) var data = HubData()

    /// What a load can read again, by what it costs.
    private struct Parts: OptionSet {
        let rawValue: Int
        static let list = Parts(rawValue: 1)    // missions, the list, reps and lessons: a few small files
        static let chats = Parts(rawValue: 2)   // the end of every recent chat file
        static let time = Parts(rawValue: 4)    // the app log, added up
        static let all: Parts = [.list, .chats, .time]
    }

    // Main thread only.
    private var watching: [NSObjectProtocol] = []
    private var ticker: Timer?
    private var looks = 0
    private var front = Front()      // as last read, to tell a real change from the timer's tick
    private var loading = false
    /// How many loads have run: the control socket reports it, to check none run while the window is away.
    private(set) var loads = 0
    private var more: Parts?         // asked for while a load was out: read once it is back
    // The loading queue only.
    private let queue = DispatchQueue(label: "point.hub.load", qos: .userInitiated)
    private var loader = Loader()

    /// The window is showing: load now, then keep up to date until `stop()`.
    func start() {
        if watching.isEmpty {
            let nc = NotificationCenter.default
            let on = { (name: Notification.Name, parts: Parts) in
                nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.load(parts) }
            }
            watching = [
                on(Missions.changed, [.list, .time]),   // a to-do's label also says where its focus time goes
                on(MissionTime.changed, .time),
                on(Reps.changed, .list),
                on(Coach.changed, .list),
                // The timer says so every second. Only a start, a stop or a new end is news.
                nc.addObserver(forName: Countdown.changed, object: nil, queue: .main) { [weak self] _ in
                    guard let self, Front.read() != self.front else { return }
                    // Read it once whoever changed the timer is done: a focus session sets
                    // itself up right after it starts its timer.
                    DispatchQueue.main.async {
                        guard !self.watching.isEmpty, Front.read() != self.front else { return }
                        self.load([])
                    }
                },
            ]
        }
        ticker?.invalidate()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        looks = 0
        MissionTime.catchUp()
        load(.all)
    }

    /// The window was put away: nothing here runs until the next `start()` or `refresh()`.
    func stop() {
        ticker?.invalidate(); ticker = nil
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        more = nil   // a load that is out still lands; nothing follows it
    }

    /// Load now. Main thread; the slow parts run off it.
    func refresh() {
        // Between start() and stop() the chats and the totals are kept fresh on their own, so
        // only the quick part is read again. Otherwise this call is all there is: read everything.
        load(ticker == nil ? .all : .list)
    }

    /// Every 5 seconds: the timer, the list if its file was written, and the chats if one of
    /// their files was written or one may have turned by its age (the loader checks both). The
    /// totals move slowly: every 30 seconds, after sorting what is new, so they have labels to go
    /// by. MissionTime.changed says when those land.
    private func look() {
        looks += 1
        var parts: Parts = .chats
        if looks % 6 == 0 {
            MissionTime.catchUp()
            parts.insert(.time)
        }
        load(parts)
    }

    /// Reads the main thread's part now and the rest on the queue, one load at a time, and
    /// publishes what comes back if it differs from what is showing.
    private func load(_ parts: Parts) {
        let front = Front.read()
        self.front = front
        guard !loading else { more = (more ?? []).union(parts); return }
        loading = true
        loads += 1
        queue.async {
            let d = self.loader.build(parts, front: front)
            DispatchQueue.main.async {
                self.loading = false
                if d != self.data {
                    self.data = d
                    NotificationCenter.default.post(name: Self.changed, object: nil)
                }
                if let more = self.more { self.more = nil; self.load(more) }
            }
        }
    }

    /// What the views would show, loaded fresh, as JSON text: for the control socket and
    /// `Point --hub-data`. It only reads: nothing is written and nothing is sorted. Any thread:
    /// off the main one, only the timer and the session are read there.
    static func dump() -> String {
        // Run outside the app bundle, the switches are kept under the app's name: look there
        // too. This adds a place to read from; it writes nothing.
        let app = "com.sksareen.point"
        if Bundle.main.bundleIdentifier != app { UserDefaults.standard.addSuite(named: app) }
        let front = Thread.isMainThread ? Front.read() : DispatchQueue.main.sync { Front.read() }
        var loader = Loader()
        let d = loader.build(.all, front: front)

        let stamp = ISO8601DateFormatter()
        stamp.timeZone = .current
        let orNull = { (value: Any?) -> Any in value ?? NSNull() }
        var o: [String: Any] = [
            "missionsOn": d.missionsOn, "timeOn": d.timeOn,
            "maintenanceToday": d.maintenanceToday, "otherToday": d.otherToday, "totalToday": d.totalToday,
            "maintenanceWeek": d.maintenanceWeek, "otherWeek": d.otherWeek, "totalWeek": d.totalWeek,
            "waiting": d.waiting, "working": d.working,
            "ships": d.ships, "claims": d.claims, "asks": d.asks,
            "labels": d.labels, "filter": orNull(d.filter),
        ]
        o["missions"] = d.missions.map {
            ["name": $0.name, "index": $0.index, "today": $0.today, "week": $0.week, "open": $0.open] as [String: Any]
        }
        o["now"] = orNull(d.now.map {
            ["task": $0.task, "mission": orNull($0.mission), "missionIndex": orNull($0.missionIndex),
             "ends": orNull($0.ends.map(stamp.string(from:))), "began": orNull($0.began.map(stamp.string(from:))),
             "focusing": $0.focusing] as [String: Any]
        })
        o["next"] = orNull(d.next.map {
            ["task": $0.task, "mission": orNull($0.mission), "missionIndex": orNull($0.missionIndex)] as [String: Any]
        })
        o["lessons"] = d.lessons.map { ["day": $0.day, "text": $0.text] }
        o["unassigned"] = d.unassigned.map { ["app": $0.app, "title": $0.title, "seconds": $0.seconds] as [String: Any] }
        let json = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return json.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// What only the main thread may read: the timer, the focus session and the list's filter.
    private struct Front: Equatable {
        var running = false
        var task = ""             // the session's task, else the timer's label
        var ends: Date?           // nil for a stopwatch
        var began: Date?          // a stopwatch's start
        var focusing = false
        var sessionTask: String?  // the running session's task and when it began: from then on
        var sessionStart: Int?    // the time counts under that task's label, whatever was in front
        var filter: String?

        static func read() -> Front {
            let timer = Countdown.shared, session = FocusSession.shared
            let current = session.current
            var f = Front(sessionTask: current?.task, sessionStart: current?.start, filter: StickyNoteController.missionFilter)
            guard timer.running else { return f }
            f.running = true
            f.task = current?.task ?? timer.label ?? ""
            f.ends = timer.end
            f.began = timer.stopwatchStart
            f.focusing = session.active
            return f
        }
    }

    /// Builds a HubData from the files, on whatever thread calls it. It keeps what it last
    /// built, so a load can read some parts again and leave the rest as they were. The main
    /// thread's part comes in as `front`, so nothing here waits for the main thread.
    private struct Loader {
        private var built = HubData()
        private var have: Parts = []
        private var written: [Date?] = []   // when the list part's files were last written
        private var day = ""                // and the day they were read on
        private var list = ""               // list.md as last read, and its missions: the Now card's
        private var missions: [Missions.Mission] = []   // next to-do follows the filter, read apart from the list
        private var chatFiles: [String: Date] = [:]     // the chat files as last read, by when each was written
        private var chatsTurn = Date.distantPast        // when one of those chats may next change state by its age
        private var today = MissionTime.Totals(), week = MissionTime.Totals()

        mutating func build(_ asked: Parts, front: Front, now: Date = Date()) -> HubData {
            var parts = asked.union(Parts.all.subtracting(have))
            // The list part is read again when one of its files was written since, or the day
            // turned: an edit made anywhere shows within one look.
            let files = [LIST_FILE, Missions.file, Reps.repsFile, Reps.lessonsFile].map {
                (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date
            }
            let heading = ListPlan.heading(for: now)
            if files != written || heading != day { parts.insert(.list) }
            written = files; day = heading

            var d = built
            if parts.contains(.list) {
                let missions = Missions.all()
                let names = Missions.labelNames(missions)
                let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
                var open: [String: Int] = [:]
                for label in Missions.counts(in: text, missions: missions).labels { open[label.name] = label.open }
                if names != d.labels { parts.insert(.time) }   // the totals go by the labels' names
                d.missionsOn = !missions.isEmpty
                d.missions = missions.enumerated().map {
                    HubData.Mission(name: $0.element.name, index: $0.offset, open: open[$0.element.name] ?? 0)
                }
                d.labels = names
                list = text; self.missions = missions
                let reps = Reps.thisWeek(now: now)
                d.ships = reps.ships; d.claims = reps.claims; d.asks = reps.asks
                d.lessons = Self.lessons()
            }
            if parts.contains(.chats) {
                // Reading every chat's end is the costly part of a look. A chat only changes when
                // its file is written, or when it has been quiet long enough to change state.
                let files = CodeChats.files(now: now)
                if !have.contains(.chats) || files != chatFiles || now >= chatsTurn {
                    let chats = CodeChats.list(now: now)
                    d.waiting = chats.filter { $0.state == .waiting }.count
                    d.working = chats.filter { $0.state == .working }.count
                    chatFiles = files
                    chatsTurn = CodeChats.nextTurn(files, after: now)
                }
            }
            if parts.contains(.time) {
                d.timeOn = d.missionsOn && MissionTime.on
                if d.timeOn {
                    let live = front.sessionTask.flatMap { task in front.sessionStart.map { (task: task, start: $0) } }
                    // Today, and Monday 00:00 to now: the week the reps are counted over.
                    // More than the 6 shown: things with a rule are taken out below.
                    let got = MissionTime.totals(since: [MissionTime.start(days: 1), MissionTime.weekStart(now)],
                                                 names: d.labels, live: live, top: 12)
                    today = got[0]; week = got[1]
                } else {
                    today = MissionTime.Totals(); week = MissionTime.Totals()
                }
            }
            // The missions were made again above, so the totals go back on every time.
            let seconds = { (t: MissionTime.Totals, name: String) in t.rows.first { $0.name == name }?.seconds ?? 0 }
            for i in d.missions.indices {
                d.missions[i].today = seconds(today, d.missions[i].name)
                d.missions[i].week = seconds(week, d.missions[i].name)
            }
            d.maintenanceToday = seconds(today, Missions.maintenance)
            d.otherToday = seconds(today, MissionTime.other)
            d.totalToday = today.total
            d.maintenanceWeek = seconds(week, Missions.maintenance)
            d.otherWeek = seconds(week, MissionTime.other)
            d.totalWeek = week.total
            // What isn't sorted yet this week, by the time counted there. A thing you set a rule for
            // was answered already, even when its label has gone since: it isn't asked about again.
            let ruled = Set(MissionTime.rules().map(\.thing.key))
            d.unassigned = week.mostlyOther.filter { $0.seconds >= MissionTime.worthSorting }.compactMap { row in
                row.thing.flatMap { t in
                    ruled.contains(t.key) || ruled.contains(Missions.key(t.app)) ? nil
                        : HubData.Thing(app: t.app, title: t.title, seconds: row.seconds)
                }
            }.prefix(6).map { $0 }

            // The filter counts only while it names a label, as on the list itself.
            let filter = d.missionsOn ? front.filter.flatMap { f in d.labels.first { $0 == f } } : nil
            if parts.contains(.list) || filter != d.filter {
                d.next = Self.next(in: list, missions: missions, names: d.labels, today: heading, filter: filter)
                Self.coach(&d, list: list, now: now)
            }
            d.filter = filter
            if front.running {
                let label = d.missionsOn && !front.task.isEmpty ? Missions.label(for: front.task, names: d.labels) : nil
                d.now = HubData.Now(task: front.task, mission: label,
                                    missionIndex: label.flatMap { l in d.missions.first { $0.name == l }?.index },
                                    ends: front.ends, began: front.began, focusing: front.focusing)
            } else {
                d.now = nil
            }
            built = d
            have.formUnion(parts)
            return d
        }

        /// What the Now card offers to start: the first of the list's "next up" order. With no
        /// missions, or nothing in that order (every open to-do is Misc or not sorted yet), the
        /// first open to-do under today's heading, else the first open one. While the list shows
        /// one label alone, the card offers from that label too: its first open to-do planned for
        /// today, else its first anywhere, else nothing.
        private static func next(in text: String, missions: [Missions.Mission], names: [String], today: String,
                                 filter: String? = nil) -> HubData.Next? {
            var item: Missions.Item?
            if let filter, !missions.isEmpty {
                let open = Missions.items(in: text).filter { $0.open && Missions.label(for: $0.text, names: names) == filter }
                item = open.first { $0.section == today } ?? open.first
            } else {
                item = missions.isEmpty ? nil : Missions.nextUp(in: text, missions: missions, today: today).first
                if item == nil {
                    let open = Missions.items(in: text).filter(\.open)
                    item = open.first { $0.section == today } ?? open.first
                }
            }
            guard let item else { return nil }
            let label = missions.isEmpty ? nil : Missions.label(for: item.text, names: names)
            return HubData.Next(task: item.text, mission: label,
                                missionIndex: label.flatMap { l in missions.firstIndex { $0.name == l } })
        }

        /// The coach's part: Next's age and first move, and the longest-sitting other to-do.
        /// Asks for advice on the open to-dos that have none (Next and the oldest first).
        private static func coach(_ d: inout HubData, list: String, now: Date) {
            let open = Missions.items(in: list).filter(\.open)
            let ages = Coach.ages(of: open, now: now)
            let age = { (t: String) in ages[Missions.key(t)] ?? 0 }
            if let task = d.next?.task {
                let a = Coach.advice(for: task)
                d.next?.days = age(task)
                d.next?.first = a?.first
                d.next?.steps = a?.steps.count ?? 0
            }
            let nextKey = d.next.map { Missions.key($0.task) }
            let oldest = open.filter { Missions.key($0.text) != nextKey && age($0.text) >= Coach.staleDays }
                .max { age($0.text) < age($1.text) }
            d.stale = oldest.map { item in
                let a = Coach.advice(for: item.text)
                return HubData.Stale(task: item.text, days: age(item.text), first: a?.first, note: a?.note, steps: a?.steps.count ?? 0)
            }
            var want = [d.next?.task, d.stale?.task].compactMap { $0 }
            want += open.sorted { age($0.text) > age($1.text) }.map(\.text)
            DispatchQueue.main.async { Coach.catchUp(want) }
        }

        /// The saved lessons, newest first, each once, at most 20.
        private static func lessons() -> [HubData.Lesson] {
            var seen = Set<String>()
            // Reps gives them newest first, in the order they were saved. Sorting by day keeps
            // that true for a file edited by hand, and leaves one day's lessons in their order.
            return Reps.lessons(limit: .max).enumerated()
                .sorted { ($1.element.day, $0.offset) < ($0.element.day, $1.offset) }
                .map { HubData.Lesson(day: $0.element.day, text: $0.element.text) }
                .filter { seen.insert($0.id).inserted }
                .prefix(20).map { $0 }
        }
    }
}

/// A panel kept up to date with the real data, for the window to mount:
/// `NSHostingView(rootView: HubLive(onHeight: { ... }) { TodayTop(data: $0) })`.
/// The panel takes the width it is given and as much height as it needs; `onHeight` says how much
/// (on the main thread, whenever it changes), so the window can make room for it.
struct HubLive<Content: View>: View {
    @ObservedObject private var model = HubModel.shared
    private let onHeight: ((CGFloat) -> Void)?
    private let content: (HubData) -> Content

    init(onHeight: ((CGFloat) -> Void)? = nil, @ViewBuilder _ content: @escaping (HubData) -> Content) {
        self.onHeight = onHeight
        self.content = content
    }

    var body: some View {
        content(model.data)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { g in Color.clear.preference(key: HubHeightKey.self, value: g.size.height) })
            .onPreferenceChange(HubHeightKey.self) { height in onHeight?(height) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct HubHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// ─── Made-up data, for drawing the views without the app ─────────────────────

extension HubData {
    /// A full day, something running.
    static var busy: HubData {
        var d = HubData()
        d.missionsOn = true
        d.timeOn = true
        d.missions = [Mission(name: "Marathon", index: 0, today: 40 * 60, week: 3 * 3600 + 600, open: 4),
                      Mission(name: "Day job", index: 1, today: 0, week: 0, open: 2),
                      Mission(name: "Side project", index: 2, today: 3 * 3600 + 600, week: 14 * 3600 + 1200, open: 5)]
        d.maintenanceToday = 25 * 60; d.otherToday = 55 * 60; d.totalToday = 5 * 3600 + 600
        d.maintenanceWeek = 5 * 3600 + 2400; d.otherWeek = 9 * 3600 + 300; d.totalWeek = 32 * 3600 + 900
        d.now = Now(task: "Book the physio appointment before the long run", mission: "Marathon", missionIndex: 0,
                    ends: Date().addingTimeInterval(18 * 60 + 42), focusing: true)
        d.next = Next(task: "Sign up for the spring half", mission: "Marathon", missionIndex: 0, days: 4,
                      first: "Open the race site and check the sign-up date", steps: 3)
        d.stale = Stale(task: "Talk to an employment attorney", days: 6,
                        first: "Search for two employment lawyers near you", note: "The real step is deciding what to ask.", steps: 3)
        d.waiting = 2; d.working = 1
        d.ships = 1; d.claims = 0; d.asks = 1
        d.lessons = [Lesson(day: "2026-03-05", text: "Posted late in the day and got fewer replies."),
                     Lesson(day: "2026-03-03", text: "Asked for feedback after shipping, not before, so nothing could change."),
                     Lesson(day: "2026-03-02", text: "The demo landed better than the write-up.")]
        d.unassigned = [Thing(app: "Browser", title: "Video site", seconds: 2 * 3600 + 600),
                        Thing(app: "Chat", seconds: 3600 + 2100),
                        Thing(app: "Mail", title: "Inbox", seconds: 48 * 60)]
        d.labels = d.missions.map(\.name) + [Missions.maintenance, Missions.misc]
        return d
    }
    /// The same day with nothing running: the Now card offers what to start.
    static var idle: HubData {
        var d = busy
        d.now = nil
        d.waiting = 0; d.working = 0
        return d
    }
    /// Missions written, nothing counted yet: no time, no reps, no lessons, one chat waiting.
    static var fresh: HubData {
        var d = HubData()
        d.missionsOn = true
        d.missions = [Mission(name: "Marathon", index: 0, open: 3), Mission(name: "Day job", index: 1, open: 0),
                      Mission(name: "Side project", index: 2, open: 1)]
        d.next = Next(task: "Sketch the first screen", mission: "Side project", missionIndex: 2)
        d.waiting = 1
        d.labels = d.missions.map(\.name) + [Missions.maintenance, Missions.misc]
        return d
    }
    /// No missions at all, a plain timer running.
    static var plain: HubData {
        var d = HubData()
        d.now = Now(task: "", mission: nil, missionIndex: nil, ends: Date().addingTimeInterval(9 * 60 + 5), focusing: false)
        d.waiting = 3
        return d
    }
    static var samples: [(name: String, data: HubData)] {
        [("busy", busy), ("idle", idle), ("fresh", fresh), ("plain", plain)]
    }
}
