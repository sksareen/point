// Focus sessions: a labeled timer that Point watches. While one runs, Point checks every few
// seconds which app is in front and how long since you last typed, and the dot brings you back
// if you drift. It reads no keys, titles or screen content, and keeps nothing once the timer ends.

import Cocoa

final class FocusSession {
    static let shared = FocusSession()

    // How long before a nudge, in seconds (Settings > Focus).
    private static let awayKey = "focusAwaySeconds"
    private static let stalledKey = "focusStalledSeconds"
    static var awaySeconds: Int {
        get { max(10, UserDefaults.standard.object(forKey: awayKey) as? Int ?? 180) }
        set { UserDefaults.standard.set(newValue, forKey: awayKey); shared.applySettings() }
    }
    /// 0 = never nudge for "in the app but not typing".
    static var stalledSeconds: Int {
        get { max(0, UserDefaults.standard.object(forKey: stalledKey) as? Int ?? 480) }
        set { UserDefaults.standard.set(newValue, forKey: stalledKey); shared.applySettings() }
    }

    private var brain: FocusBrain?
    private var ticker: Timer?
    private var end: Date?            // the timer this session belongs to
    private var item: String?         // the to-do's full words, to tick it on Done
    private var listening = false
    private var observers: [NSObjectProtocol] = []

    /// A session's timer is running (watching may have been stopped).
    var active: Bool { brain != nil }
    var watching: Bool { brain.map { !$0.stopped } ?? false }
    var taskAppNames: [String] { (brain?.taskApps ?? []).map(Self.name(of:)) }
    var taskApps: [String] { brain?.taskApps ?? [] }

    func start(label: String?, minutes: Int) {
        endSession()
        Countdown.shared.start(minutes: minutes, label: label)
        end = Countdown.shared.end
        item = label
        brain = FocusBrain(away: Double(Self.awaySeconds), stalled: Double(Self.stalledSeconds),
                           own: Bundle.main.bundleIdentifier)
        let nc = NotificationCenter.default
        observers = [
            // The session lives and dies with its timer: done, cancelled or replaced all end it.
            nc.addObserver(forName: Countdown.changed, object: nil, queue: .main) { [weak self] _ in
                guard let self, Countdown.shared.end != self.end else { return }
                self.endSession()
            },
            nc.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { [weak self] note in
                self?.listening = note.object as? Bool ?? false
            },
        ]
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        let what = Countdown.shared.label.map { "Focus: \($0)" } ?? "Focus"
        showToast("\(what) · \(Countdown.menuTitle(minutes: minutes))")
    }

    /// Stop nudging; the timer keeps running.
    func stopWatching() { brain?.stop() }

    /// Finished: tick the to-do (if it came from the list) and end the timer.
    func done() {
        if let item { Self.tick(item: item) }
        endSession()
        Countdown.shared.cancel()
    }

    func snooze(minutes: Int) {
        brain?.snooze(until: Date().timeIntervalSinceReferenceDate + Double(minutes * 60))
    }

    /// The app in front counts as on task too.
    func addFrontApp() {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        brain?.add(app: id, now: Date().timeIntervalSinceReferenceDate)
    }

    private func endSession() {
        ticker?.invalidate(); ticker = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        brain = nil; end = nil; item = nil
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
        let reading = FocusBrain.Reading(now: Date().timeIntervalSinceReferenceDate,
                                         front: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                         keyIdle: key, anyIdle: any, listening: listening)
        guard let action = brain?.read(reading) else { return }
        let dot = CompanionDot.shared
        let label = Countdown.shared.label
        let ask = label.map { "\($0)?" } ?? "Back to it?"
        switch action {
        case .watching(let app): dot.say("Watching: \(Self.name(of: app))")
        case .ask, .stalled: dot.say(ask)
        case .askHarder:
            let left = Int((Countdown.shared.remaining / 60).rounded(.up))
            dot.say("\(label ?? "Back to it") · \(left) min left")
            dot.bounce()
        case .flyTo(let app): dot.nudge(ask, app: app)
        case .back: dot.say(label.map { "Back to: \($0)" } ?? "Back to it?")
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
        guard s.active else {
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
}
