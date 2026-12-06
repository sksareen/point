// The app-stay log: which app was in front, from when to when. Off unless you turn it on
// (Settings > What Point sees). It is what lets Point answer "how long do I stay on one thing?".
// One line per stay in stays.jsonl, on this Mac only: the app's name and two times. No window
// titles, no keys, no screen. Time away from the keyboard isn't counted. Kept for 90 days.

import Cocoa

final class StayLog {
    static let shared = StayLog()
    static let settingKey = "stayLog"
    static var url: URL { POINT_DIR.appendingPathComponent("stays.jsonl") }
    private static var openURL: URL { POINT_DIR.appendingPathComponent("stays-open.json") }
    private static let idleAfter = 180.0   // no input for this long: you're not at the Mac
    private static let keepDays = 90

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: settingKey) }
        set { UserDefaults.standard.set(newValue, forKey: settingKey); shared.apply() }
    }

    private var open: Stay?
    private var ticker: Timer?
    private var observers: [NSObjectProtocol] = []

    /// Start or stop logging to match the setting. Called at launch and when the switch flips.
    func apply() {
        let on = Self.enabled
        if on, ticker == nil {
            recoverOpenStay()
            prune()
            let ws = NSWorkspace.shared.notificationCenter
            observers = [
                ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    self?.switchTo(app?.localizedName)
                },
                ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.close(at: Date())
                },
            ]
            let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            ticker = t
            switchTo(NSWorkspace.shared.frontmostApplication?.localizedName)
        } else if !on, ticker != nil {
            close(at: Date())
            ticker?.invalidate(); ticker = nil
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            observers = []
        }
    }

    /// At quit.
    func flush() { if ticker != nil { close(at: Date()) } }

    func deleteAll() {
        open = nil
        try? FileManager.default.removeItem(at: Self.url)
        try? FileManager.default.removeItem(at: Self.openURL)
        if ticker != nil { switchTo(NSWorkspace.shared.frontmostApplication?.localizedName) }
    }

    private func switchTo(_ app: String?) {
        let now = Date()
        if open?.app == app { return }
        close(at: now)
        guard let app, Self.idle() < Self.idleAfter else { return }
        open = Stay(app: app, start: Int(now.timeIntervalSince1970), end: Int(now.timeIntervalSince1970))
    }

    private func tick() {
        let idle = Self.idle()
        if idle >= Self.idleAfter {
            close(at: Date().addingTimeInterval(-idle))   // the stay ended when the input did
        } else if open == nil {
            switchTo(NSWorkspace.shared.frontmostApplication?.localizedName)
        } else {
            // Checkpoint, so a crash or a forced quit loses nothing.
            open?.end = Int(Date().timeIntervalSince1970)
            if let open, let data = try? JSONEncoder().encode(open) { try? data.write(to: Self.openURL, options: .atomic) }
        }
    }

    private func close(at date: Date) {
        guard var stay = open else { return }
        open = nil
        try? FileManager.default.removeItem(at: Self.openURL)
        stay.end = max(stay.start, Int(date.timeIntervalSince1970))
        Self.append(stay)
    }

    private func recoverOpenStay() {
        guard let data = try? Data(contentsOf: Self.openURL), let stay = try? JSONDecoder().decode(Stay.self, from: data) else { return }
        try? FileManager.default.removeItem(at: Self.openURL)
        Self.append(stay)
    }

    private static func append(_ stay: Stay) {
        guard stay.seconds >= 2, let data = try? JSONEncoder().encode(stay) else { return }
        let line = data + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private static func idle() -> Double {
        let since = { (t: CGEventType) in CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) }
        return [since(.keyDown), since(.mouseMoved), since(.leftMouseDown), since(.scrollWheel), since(.leftMouseDragged)].min() ?? 0
    }

    private func prune() {
        let cutoff = Int(Date().timeIntervalSince1970) - Self.keepDays * 86400
        let all = Self.load(since: 0)
        let kept = all.filter { $0.end >= cutoff }
        guard kept.count < all.count else { return }
        let text = kept.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
        try? (text + (kept.isEmpty ? "" : "\n")).write(to: Self.url, atomically: true, encoding: .utf8)
    }

    /// Finished stays that ended at or after `since`, plus the one in progress.
    static func load(since: Int) -> [Stay] {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var out = text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Stay.self, from: Data($0.utf8)) }
            .filter { $0.end >= since }
        if var now = shared.open { now.end = Int(Date().timeIntervalSince1970); out.append(now) }
        return out
    }

    static func stats(days: Int) -> SeenStats {
        let start = days <= 1 ? Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
                              : Int(Date().timeIntervalSince1970) - days * 86400
        return SeenStats(load(since: start))
    }

    /// Menu bar > What do you see? : the dot answers.
    static func tell() {
        guard enabled else {
            CompanionDot.shared.say("I'm not keeping track yet. Turn on the activity log in Settings, under What Point sees.")
            return
        }
        let today = stats(days: 1)
        let week = stats(days: 7)
        // Today if there's enough of it, the week otherwise.
        CompanionDot.shared.say(today.activeSeconds >= 1800 || week.days <= 1 ? today.sentence(period: "today") : week.sentence(period: "this week"))
    }
}
