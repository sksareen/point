// Focus sessions: a labeled timer that Point watches. While one runs, Point checks every few
// seconds which app is in front and how long since you last typed, and the dot brings you back
// if you drift. It reads no keys, titles or screen content. When a session ends, one line goes into
// focus-sessions.jsonl: the task, the time on it, where you went when you left, and how it ended.

import Cocoa

final class FocusSession {
    static let shared = FocusSession()

    // How long before a nudge, in seconds (Settings > Focus).
    private static let awayKey = "focusAwaySeconds"
    private static let stalledKey = "focusStalledSeconds"
    private static let taskAppsKey = "focusTaskApps"   // task name → the app it was done in last time
    static var awaySeconds: Int {
        get { max(10, UserDefaults.standard.object(forKey: awayKey) as? Int ?? 180) }
        set { UserDefaults.standard.set(newValue, forKey: awayKey); shared.applySettings() }
    }
    /// 0 = never nudge for "in the app but not typing".
    static var stalledSeconds: Int {
        get { max(0, UserDefaults.standard.object(forKey: stalledKey) as? Int ?? 480) }
        set { UserDefaults.standard.set(newValue, forKey: stalledKey); shared.applySettings() }
    }

    /// One line per finished session: what it was, how long, where the time went.
    static var logURL: URL { POINT_DIR.appendingPathComponent("focus-sessions.jsonl") }

    private var brain: FocusBrain?
    private var ticker: Timer?
    private var end: Date?            // the timer this session belongs to
    private var began = Date()
    private var planned = 0
    private var item: String?         // the task's full words
    private var fromList = false
    private var continues: Int?       // id of the session this one extends
    private var listening = false
    private var observers: [NSObjectProtocol] = []
    private var names: [String: String] = [:]   // bundle id → app name, as seen

    /// The session that just ended and is waiting for "how did it go?".
    private(set) var asking: (id: Int, task: String?, fromList: Bool, apps: [String])?

    /// A session's timer is running (watching may have been stopped).
    var active: Bool { brain != nil }
    /// The running session's task and when it began; nil with no session or no task. Main thread.
    var current: (task: String, start: Int)? { active ? item.map { ($0, Int(began.timeIntervalSince1970)) } : nil }
    var watching: Bool { brain.map { !$0.stopped } ?? false }
    var taskAppNames: [String] { (brain?.taskApps ?? []).map { names[$0] ?? Self.name(of: $0) } }
    var taskApps: [String] { brain?.taskApps ?? [] }
    /// "82%" once there's enough to say; shown beside the timer on the dot.
    var liveShare: String? { brain?.share.map { "\(Int(($0 * 100).rounded()))%" } }

    func start(label: String?, minutes: Int, fromList: Bool = false, continuing: Int? = nil, apps: [String] = []) {
        endSession(why: "replaced")
        asking = nil
        let label = label.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        Countdown.shared.start(minutes: minutes, label: label)
        end = Countdown.shared.end
        began = Date(); planned = minutes
        item = label; self.fromList = fromList; continues = continuing
        var b = FocusBrain(away: Double(Self.awaySeconds), stalled: Double(Self.stalledSeconds),
                           own: Bundle.main.bundleIdentifier)
        // The app this task was done in last time, if it's running: no need to guess again.
        var known = apps
        if known.isEmpty, let label, let saved = (UserDefaults.standard.dictionary(forKey: Self.taskAppsKey) as? [String: String])?[label] { known = [saved] }
        for app in known where !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty {
            b.add(app: app, now: Date().timeIntervalSinceReferenceDate)
        }
        brain = b
        let nc = NotificationCenter.default
        observers = [
            // The session lives and dies with its timer: done, cancelled or replaced all end it.
            nc.addObserver(forName: Countdown.changed, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.brain != nil, Countdown.shared.end != self.end else { return }
                let c = Countdown.shared
                let ranOut = c.end == nil && (c.finishedAt.map { -$0.timeIntervalSinceNow < 3 } ?? false)
                self.endSession(why: ranOut ? "finished" : c.end == nil ? "cancelled" : "replaced")
            },
            nc.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { [weak self] note in
                self?.listening = note.object as? Bool ?? false
            },
        ]
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        let what = Countdown.shared.label.map { "Focus: \($0)" } ?? "Focus"
        let watchingLine = taskAppNames.isEmpty ? "" : " · watching \(taskAppNames.joined(separator: ", "))"
        showToast("\(what) · \(Countdown.menuTitle(minutes: minutes))\(watchingLine)")
    }

    /// Point is quitting: keep what the session had so far.
    func flush() { endSession(why: "quit") }

    /// Stop nudging; the timer keeps running and the record keeps counting.
    func stopWatching() { brain?.stop() }

    /// This session's timer was given more time (Countdown.extend). Called before the timer says
    /// it changed, so the new end isn't taken for another timer replacing this one. The record
    /// keeps counting, and its planned minutes grow by what was added.
    func timerExtended(from old: Date, to new: Date) {
        guard brain != nil, end == old else { return }
        end = new
        planned += Int((new.timeIntervalSince(old) / 60).rounded())
    }

    /// Finished before the timer: end it, and that answers the question too.
    func done() {
        // The menu was open when the timer ran out: this is now the answer to "how did it go?".
        guard active else { answer("done"); return }
        let id = endSession(why: "early")
        Countdown.shared.cancel()
        if let id { asking = nil; Self.setOutcome("done", for: id) }
        if fromListAtEnd, let lastItem { Self.tick(item: lastItem) }
    }
    private var lastItem: String?
    private var fromListAtEnd = false

    func snooze(minutes: Int) {
        brain?.snooze(until: Date().timeIntervalSinceReferenceDate + Double(minutes * 60))
    }

    /// The app in front counts as on task too.
    func addFrontApp() {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
        names[id] = app.localizedName
        brain?.add(app: id, now: Date().timeIntervalSinceReferenceDate)
    }

    // ─── The end question ────────────────────────────────────────────────────

    /// done, more_time or stopped: your answer to "how did it go?".
    func answer(_ outcome: String, moreMinutes: Int = 10) {
        guard let a = asking else { return }
        asking = nil
        Self.setOutcome(outcome, for: a.id)
        switch outcome {
        case "done": if a.fromList, let task = a.task { Self.tick(item: task) }
        case "more_time": start(label: a.task, minutes: moreMinutes, fromList: a.fromList, continuing: a.id, apps: a.apps)
        default: break
        }
    }

    // ─── The record ──────────────────────────────────────────────────────────

    /// Ends the session and writes its line. Returns the record's id.
    @discardableResult
    private func endSession(why: String) -> Int? {
        ticker?.invalidate(); ticker = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let b = brain else { return nil }
        brain = nil; end = nil
        lastItem = item; fromListAtEnd = fromList
        let id = Int(began.timeIntervalSince1970)
        let total = b.onTaskSeconds + b.awaySeconds
        let name = { (id: String) in self.names[id] ?? Self.name(of: id) }
        var record: [String: Any] = [
            "id": id, "start": id, "end": Int(Date().timeIntervalSince1970),
            "task": item ?? NSNull(), "from_list": fromList, "planned_minutes": planned,
            "ended": why,                       // finished (timer ran out), early, cancelled, replaced, quit
            "outcome": NSNull(),                // your answer: done, more_time, stopped
            "task_apps": b.taskApps.map(name),
            "on_task_seconds": Int(b.onTaskSeconds), "away_seconds": Int(b.awaySeconds),
            "idle_seconds": Int(b.idleSeconds), "settling_seconds": Int(b.settlingSeconds),
            "on_task_share": total > 0 ? ((b.onTaskSeconds / total) * 100).rounded() / 100 : NSNull(),
            "first_drift_seconds": b.firstDrift.map { Int($0) } ?? NSNull(),
            "glances": b.glances,
            "trips": b.allTrips.map { t in
                ["start": Int(t.start), "seconds": Int(t.seconds),
                 "apps": Dictionary(uniqueKeysWithValues: t.apps.map { ($0.key, Int($0.value)) })] as [String: Any] },
            "nudges": b.nudgeLog.map { n in
                ["kind": n.kind, "at": Int(n.at), "back_after": n.backAfter.map { Int($0) } ?? NSNull()] as [String: Any] },
            "snoozes": b.snoozes, "watching_stopped": b.stopped,
        ]
        if let continues { record["continues"] = continues }
        // A session too short to mean anything (started by mistake) isn't kept.
        guard why == "finished" || Date().timeIntervalSince(began) >= 60 else { item = nil; return nil }
        Self.append(record)
        if let task = item, let app = b.taskApps.first {
            var saved = UserDefaults.standard.dictionary(forKey: Self.taskAppsKey) as? [String: String] ?? [:]
            saved[task] = app
            UserDefaults.standard.set(saved, forKey: Self.taskAppsKey)
        }
        if why == "finished" {
            asking = (id, item, fromList, b.taskApps)
            // After the timer's own "now" has had its moment.
            let line = Self.summary(b, task: item) + " Done, another 10, or stop?"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { CompanionDot.shared.say(line, mood: .attention) }
        }
        item = nil
        return id
    }

    /// "22 of 25 min on task. First drift at 9 min. Away twice, mostly Messages."
    static func summary(_ b: FocusBrain, task: String?) -> String {
        let active = b.onTaskSeconds + b.awaySeconds
        guard !b.taskApps.isEmpty, active >= 60 else { return "\(task ?? "Focus"): time's up." }
        var s = "\(Int((b.onTaskSeconds / 60).rounded())) of \(Int((active / 60).rounded())) min on task."
        let trips = b.allTrips
        if trips.isEmpty {
            s += " You never left for more than a minute."
        } else {
            if let first = b.firstDrift {
                s += first < 90 ? " First drift in the first minute." : " First drift at \(Int((first / 60).rounded())) min."
            }
            var by: [String: Double] = [:]
            for t in trips { for (app, sec) in t.apps { by[app, default: 0] += sec } }
            let top = by.max { $0.value < $1.value }?.key ?? ""
            s += " Away \(trips.count == 1 ? "once" : "\(trips.count) times"), mostly \(top)."
        }
        return s
    }

    private static func append(_ record: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        let line = data + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: logURL) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: logURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logURL.path)
        }
    }

    static func sessions(last n: Int = 50) -> [[String: Any]] {
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").suffix(n).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    private static func setOutcome(_ outcome: String, for id: Int) {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return }
        var lines = text.split(separator: "\n").map(String.init)
        guard let i = lines.lastIndex(where: { $0.contains("\"id\":\(id),") }),
              var rec = (try? JSONSerialization.jsonObject(with: Data(lines[i].utf8))) as? [String: Any] else { return }
        rec["outcome"] = outcome
        guard let data = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        lines[i] = line
        try? (lines.joined(separator: "\n") + "\n").write(to: logURL, atomically: true, encoding: .utf8)
    }

    private func applySettings() {
        brain?.away = Double(Self.awaySeconds)
        brain?.stalled = Double(Self.stalledSeconds)
    }

    private func tick() {
        guard brain != nil else { return }
        let idle = { (type: CGEventType) in CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
        let key = idle(.keyDown)
        let any = [key, idle(.mouseMoved), idle(.leftMouseDown), idle(.scrollWheel), idle(.leftMouseDragged)].min() ?? key
        let front = NSWorkspace.shared.frontmostApplication
        if let id = front?.bundleIdentifier, let n = front?.localizedName { names[id] = n }
        let reading = FocusBrain.Reading(now: Date().timeIntervalSinceReferenceDate,
                                         front: front?.bundleIdentifier, frontName: front?.localizedName,
                                         keyIdle: key, anyIdle: any, listening: listening)
        guard let action = brain?.read(reading) else { return }
        let dot = CompanionDot.shared
        let label = Countdown.shared.label
        let ask = label.map { "\($0)?" } ?? "Back to it?"
        switch action {
        case .watching(let app): dot.say("Watching: \(names[app] ?? Self.name(of: app))")
        case .ask, .stalled: dot.say(ask, mood: .remind)
        case .askHarder:
            let left = Int((Countdown.shared.remaining / 60).rounded(.up))
            dot.say("\(label ?? "Back to it") · \(left) min left", mood: .remind)
            dot.bounce()
        case .flyTo(let app): dot.nudge(ask, app: app)
        case .back: dot.say(label.map { "Back to: \($0)" } ?? "Back to it?", mood: .remind)
        case .giveUp: dot.say("I'll stop asking")
        }
    }

    static func name(of bundleID: String) -> String {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? bundleID
    }

    /// Mark the list item done in list.md; whatever keeps the list reads the change back.
    private static func tick(item: String) {
        guard let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return }
        var lines = text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "- [ ] \(item)" }) else { return }
        lines[i] = lines[i].replacingOccurrences(of: "- [ ] ", with: "- [x] ")
        try? lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8)
    }
}

/// Menu bar > Focus. Start a session, or answer a nudge: more time, this app counts, done, stop.
final class FocusMenu: NSObject, NSMenuDelegate {
    static let shared = FocusMenu()

    func item() -> NSMenuItem {
        let item = NSMenuItem(title: "Focus", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = FocusSession.shared
        func add(_ title: String, _ action: Selector?, tag: Int = 0, enabled: Bool = true) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.tag = tag; i.isEnabled = enabled
            menu.addItem(i)
        }
        if !s.active, let q = s.asking {
            add("How did \(q.task ?? "it") go?", nil, enabled: false)
            add("Done", #selector(answerDone))
            add("More time (10 minutes)", #selector(answerMore))
            add("Stopped", #selector(answerStopped))
            menu.addItem(.separator())
        }
        guard s.active else {
            if case .item(let item)? = Offers.shared.pending {
                add("Start: \(Offers.tryMinutes) minutes on “\(item.count > 32 ? String(item.prefix(31)) + "…" : item)”", #selector(acceptOffer))
            } else {
                add("Suggest something from my list", #selector(suggest))
            }
            menu.addItem(.separator())
            add("Watch me for…", nil, enabled: false)
            for m in Countdown.presets { add(Countdown.menuTitle(minutes: m), #selector(start(_:)), tag: m) }
            return
        }
        let apps = s.taskAppNames
        let status = !s.watching ? "Not watching (timer only)"
            : apps.isEmpty ? "Watching: the first app you type in" : "Watching: \(apps.joined(separator: ", "))"
        add(status, nil, enabled: false)
        menu.addItem(.separator())
        if s.watching {
            add("Give me 10 minutes", #selector(snooze))
            if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
               id != Bundle.main.bundleIdentifier, !s.taskApps.contains(id) {
                add("\(front.localizedName ?? "This app") counts too", #selector(addApp))
            }
        }
        add("Done", #selector(done))
        if s.watching { add("Stop watching", #selector(stop)) }
    }

    @objc private func start(_ sender: NSMenuItem) { FocusSession.shared.start(label: nil, minutes: sender.tag) }
    @objc private func snooze() { FocusSession.shared.snooze(minutes: 10) }
    @objc private func addApp() { FocusSession.shared.addFrontApp() }
    @objc private func done() { FocusSession.shared.done() }
    @objc private func stop() { FocusSession.shared.stopWatching() }
    @objc private func acceptOffer() { Offers.shared.accept() }
    @objc private func suggest() { Offers.shared.suggest() }
    @objc private func answerDone() { FocusSession.shared.answer("done") }
    @objc private func answerMore() { FocusSession.shared.answer("more_time") }
    @objc private func answerStopped() { FocusSession.shared.answer("stopped") }
}
