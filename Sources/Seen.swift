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
    /// Two answers: by app, from the activity log (if it's on), then by subject, from your captures.
    static func tell() {
        var wait = 0.0
        if enabled {
            let today = stats(days: 1)
            let week = stats(days: 7)
            // Today if there's enough of it, the week otherwise.
            let line = today.activeSeconds >= 1800 || week.days <= 1 ? today.sentence(period: "today") : week.sentence(period: "this week")
            CompanionDot.shared.say(line)
            wait = min(20, 5 + Double(line.count) * 0.1) + 0.5
        } else {
            CompanionDot.shared.say("Reading what you've said…")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { SubjectReading.tell() }
    }
}

/// Reads what you said in your captures and works out which subject each was about, the way
/// Reflect reads them: through Claude Code on this Mac. Labels are kept in subjects.json so a
/// capture is only read once.
enum SubjectReading {
    static var cacheURL: URL { POINT_DIR.appendingPathComponent("subjects.json") }
    private static let days = 14
    private static var running = false

    struct Capture { var id: String; var time: Int; var app: String; var text: String }

    static func captures(days: Int = days) -> [Capture] {
        let cutoff = Int(Date().timeIntervalSince1970) - days * 86400
        let iso = ISO8601DateFormatter()
        let files = ((try? FileManager.default.contentsOfDirectory(at: CAPTURES_DIR, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("point_") }
        var out: [Capture] = []
        for f in files {
            guard let data = try? Data(contentsOf: f),
                  let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let when = (m["created_at"] as? String).flatMap(iso.date(from:)) else { continue }
            let time = Int(when.timeIntervalSince1970)
            let words = ((m["reference"] as? String) ?? (m["transcript"] as? String) ?? "")
                .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            guard time >= cutoff, !words.isEmpty else { continue }
            out.append(Capture(id: f.deletingPathExtension().lastPathComponent, time: time,
                               app: (m["app"] as? String) ?? "-", text: words.prefix(70).joined(separator: " ")))
        }
        return out.sorted { $0.time < $1.time }
    }

    static func loadCache() -> [String: String] {
        ((try? Data(contentsOf: cacheURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]) ?? [:]
    }

    /// From the labels already on disk; no reading. Nil if nothing has been labelled yet.
    static func cachedStats(days: Int = days) -> SubjectStats? {
        let cache = loadCache()
        let said = captures(days: days).compactMap { c in cache[c.id].map { Said(time: c.time, subject: $0) } }
        return said.isEmpty ? nil : SubjectStats(said)
    }

    enum Failure: LocalizedError {
        case noClaude, failed(String)
        var errorDescription: String? {
            switch self {
            case .noClaude: return "I need Claude Code to read your captures, and I couldn't find it on this Mac."
            case .failed(let why): return "I couldn't read your captures: \(why)"
            }
        }
    }

    /// Labels whatever is new, then returns the stats. Call off the main thread.
    static func read() throws -> SubjectStats {
        let all = captures()
        var cache = loadCache()
        // Sittings (a break of 30 minutes splits them). A sitting with anything new is read whole,
        // so a new capture is judged next to its neighbours.
        var sittings: [[Capture]] = []
        for c in all {
            if let last = sittings.last?.last, c.time - last.time <= SubjectStats.sittingGap { sittings[sittings.count - 1].append(c) }
            else { sittings.append([c]) }
        }
        let fresh = sittings.filter { s in s.contains { cache[$0.id] == nil } }
        if !fresh.isEmpty {
            guard let bin = Agents.claudeBinary else { throw Failure.noClaude }
            // A few sittings per request (about 80 captures), several requests at once.
            var batches: [[[Capture]]] = []
            for s in fresh {
                if let last = batches.last, last.reduce(0, { $0 + $1.count }) + s.count <= 80 { batches[batches.count - 1].append(s) }
                else { batches.append([s]) }
            }
            let known = Array(Set(cache.values)).sorted().prefix(80).joined(separator: "; ")
            let lock = NSLock()
            var labelled = 0
            DispatchQueue.concurrentPerform(iterations: batches.count) { k in
                guard let names = label(batches[k], known: known, bin: bin) else { return }
                lock.lock()
                for (id, name) in names { cache[id] = name; labelled += 1 }
                lock.unlock()
            }
            guard labelled > 0 else { throw Failure.failed("Claude Code didn't answer in a form I could use. Try again.") }
            // Only keep labels for captures that still exist in the window.
            let live = Set(all.map(\.id))
            cache = cache.filter { live.contains($0.key) }
            if let out = try? JSONSerialization.data(withJSONObject: cache, options: [.sortedKeys]) {
                try? out.write(to: cacheURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
            }
        }
        return SubjectStats(all.compactMap { c in cache[c.id].map { Said(time: c.time, subject: $0) } })
    }

    /// One request: capture id → thread name, for the lines Claude answered. Nil if it couldn't be read.
    private static func label(_ sittings: [[Capture]], known: String, bin: String) -> [String: String]? {
        let numbered = sittings.flatMap { $0 }
        var n = 0
        let clock = DateFormatter(); clock.dateFormat = "MMM d HH:mm"
        let body = sittings.map { s in
            s.map { c -> String in
                defer { n += 1 }
                return "\(n). [\(clock.string(from: Date(timeIntervalSince1970: TimeInterval(c.time)))), \(c.app)] \(c.text)"
            }.joined(separator: "\n")
        }.joined(separator: "\n\n--- a break ---\n\n")
        let prompt = """
        Below are things one person dictated to their computer, in order, with the time and the app they were in. Lines saying "a break" separate sittings. Most are instructions to an AI assistant.

        Group them into threads. A thread is one piece of work or one subject the person is attending to (e.g. "sticky pad list", "wedding website", "research on X"). A follow-up, correction or "yes do it" belongs to the thread it continues. A new feature of the same product is the same thread only if it clearly continues the same piece of work; an unrelated request is a new thread. The person may leave a thread and come back to it: use exactly the same thread name then. Thread names are 2 to 5 plain words.
        \(known.isEmpty ? "" : "\nThread names already in use (reuse one when it fits): \(known)\n")
        Reply with ONLY a JSON object that maps every line number to its thread name, like {"0": "name", "1": "name"}. Include all \(numbered.count) lines.

        \(body)
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-p", "--safe-mode", "--model", "sonnet", "--output-format", "json",
                       "--no-session-persistence", "--allowedTools", ""]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        stdin.fileHandleForWriting.write(prompt.data(using: .utf8)!)
        try? stdin.fileHandleForWriting.close()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (envelope["is_error"] as? Bool) != true, let text = envelope["result"] as? String,
              let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let map = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any] else {
            NSLog("Point: subject reading got no usable answer (exit \(p.terminationStatus)): \(String(data: data.prefix(300), encoding: .utf8) ?? "")")
            return nil
        }
        var out: [String: String] = [:]
        for (key, value) in map {
            guard let i = Int(key), numbered.indices.contains(i), let name = value as? String, !name.isEmpty else { continue }
            out[numbered[i].id] = String(name.prefix(60))
        }
        return out.isEmpty ? nil : out
    }

    /// The dot's second answer: by subject. Slow the first time (it reads two weeks of captures).
    static func tell() {
        guard !running else { return }
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            let line: String
            do { line = try read().sentence(period: "these two weeks") }
            catch { line = error.localizedDescription }
            DispatchQueue.main.async { running = false; CompanionDot.shared.say(line) }
        }
    }
}
