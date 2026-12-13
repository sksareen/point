// A simple countdown timer, set from the menu bar (Timer). In memory only, one at a time:
// starting a new one replaces the old. The companion dot shows it as a ring that winds down,
// plus the time left when the cursor rests; with the dot off, the menu bar icon shows the time.

import Cocoa

final class Countdown {
    static let shared = Countdown()
    /// Posted on start, cancel, finish and every tick.
    static let changed = Notification.Name("PointCountdownChanged")

    /// Posted when the menu's preset lengths change in Settings.
    static let presetsChanged = Notification.Name("PointTimerPresetsChanged")
    private static let presetsKey = "timerPresets"
    static let defaultPresets = [5, 10, 15, 25, 45, 60]

    private(set) var end: Date?
    private(set) var total: TimeInterval = 0
    /// Set while the stopwatch runs. The stopwatch and the timer share the ring, so only one runs.
    private(set) var stopwatchStart: Date?
    private var ticker: Timer?
    /// What the timer is for, e.g. a to-do from the sticky's list ("Stretch"). Nil for a plain timer.
    private(set) var label: String?

    var running: Bool { end != nil || stopwatchStart != nil }
    var isStopwatch: Bool { stopwatchStart != nil }
    var remaining: TimeInterval { max(0, end?.timeIntervalSinceNow ?? 0) }
    var elapsed: TimeInterval { max(0, stopwatchStart.map { -$0.timeIntervalSinceNow } ?? 0) }  // max: the clock can be set back
    /// Timer: 1 at the start, 0 when time is up. Stopwatch: fills once a minute, like a second hand.
    var fraction: Double {
        if isStopwatch { return elapsed.truncatingRemainder(dividingBy: 60) / 60 }
        return total > 0 ? min(1, remaining / total) : 0
    }
    /// What the dot and menu show: time left, or time elapsed.
    var displayText: String { isStopwatch ? Self.format(elapsed, roundUp: false) : Self.format(remaining) }
    /// The dot's resting label: "Stretch · 7:42", or just the time.
    var labeledText: String {
        let time = label.map { "\($0) · \(displayText)" } ?? displayText
        // In a focus session: how much of it has been on the task so far.
        return FocusSession.shared.liveShare.map { "\(time) · \($0)" } ?? time
    }

    /// The menu's lengths in minutes, from Settings, e.g. "5, 10, 25".
    static var presets: [Int] {
        get {
            let saved = (UserDefaults.standard.string(forKey: presetsKey) ?? "")
                .split(separator: ",").compactMap { parseMinutes(String($0)) }
            return saved.isEmpty ? defaultPresets : saved
        }
        set {
            UserDefaults.standard.set(newValue.map(String.init).joined(separator: ", "), forKey: presetsKey)
            NotificationCenter.default.post(name: presetsChanged, object: nil)
        }
    }

    /// "1 hour 30 minutes" style, for the menu.
    static func menuTitle(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        let hours = h == 0 ? nil : "\(h) hour\(h == 1 ? "" : "s")"
        let mins = m == 0 ? nil : "\(m) minute\(m == 1 ? "" : "s")"
        return [hours, mins].compactMap { $0 }.joined(separator: " ")
    }

    func startStopwatch() {
        stop()
        stopwatchStart = Date()
        startTicking()
        changedNow()
    }

    func stopStopwatch() {
        guard isStopwatch else { return }
        let time = Self.format(elapsed, roundUp: false)
        stop()
        showToast("Stopwatch: \(time)")
        changedNow()
    }

    func start(minutes: Int, label: String? = nil) { start(seconds: minutes * 60, label: label) }

    func start(seconds: Int, label: String? = nil) {
        chimes.forEach { $0.invalidate() }
        chimes = []
        stopwatchStart = nil
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = trimmed.isEmpty ? nil : (trimmed.count > 28 ? String(trimmed.prefix(27)) + "…" : trimmed)
        total = TimeInterval(seconds)
        end = Date().addingTimeInterval(total)
        startTicking()
        changedNow()
    }

    /// More time on the running timer: it ends that much later, under the same label, and the
    /// ring grows to match. False, and nothing happens, for a stopwatch or with no timer running.
    @discardableResult
    func extend(seconds: Int) -> Bool {
        guard let old = end, seconds > 0 else { return false }
        let new = old.addingTimeInterval(TimeInterval(seconds))
        end = new
        total += TimeInterval(seconds)
        // A focus session ends itself when its timer's end changes. It hears first that this
        // is the same timer running longer, so it and its record keep going.
        FocusSession.shared.timerExtended(from: old, to: new)
        changedNow()
        return true
    }

    private func startTicking() {
        ticker?.invalidate()
        // .common so it keeps ticking while a menu is open.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func cancel() {
        guard running else { return }
        stop()
        changedNow()
    }

    private func tick() {
        if !isStopwatch && remaining <= 0 { finish() } else { changedNow() }
    }

    /// When the last timer ran out (as opposed to being cancelled or replaced).
    private(set) var finishedAt: Date?

    private func finish() {
        let what = label
        stop()
        finishedAt = Date()
        chime()
        // A reminder says "Stretch, now"; a focus session's own summary follows, so just mark the time.
        showToast(what.map { FocusSession.shared.active ? "\($0): time's up" : "\($0), now" } ?? "Timer done")
        CompanionDot.shared.flashTimerDone()
        changedNow()
    }

    /// Three chimes, a breath, three more: one is easy to miss with your head down.
    /// Starting or cancelling a timer cuts the rest short.
    private var chimes: [Timer] = []
    private func chime() {
        chimes.forEach { $0.invalidate() }
        chimes = [0, 0.7, 1.4, 3.0, 3.7, 4.4].map { delay in
            let t = Timer(timeInterval: delay, repeats: false) { _ in
                // A copy each time: one NSSound won't start again while it's still ringing.
                (NSSound(named: "Glass")?.copy() as? NSSound)?.play()
            }
            RunLoop.main.add(t, forMode: .common)
            return t
        }
    }

    private func stop() {
        chimes.forEach { $0.invalidate() }
        chimes = []
        ticker?.invalidate()
        ticker = nil
        end = nil
        stopwatchStart = nil
        label = nil
    }

    private func changedNow() {
        CompanionDot.shared.timerChanged()
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// "12:34", or "1:02:05" from an hour up. A timer rounds up, so a fresh 25-minute one reads 25:00;
    /// the stopwatch rounds down, so it reads 0:00 at the start.
    static func format(_ seconds: TimeInterval, roundUp: Bool = true) -> String {
        let s = Int(seconds.rounded(roundUp ? .up : .down))
        let h = s / 3600, m = s / 60 % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// Minutes from "20" (20 min) or "1:30" (1 h 30 min). Nil if it isn't one of those, or isn't 1 min…24 h.
    static func parseMinutes(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        let digits = { (s: Substring) in !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } }
        guard parts.allSatisfy(digits) else { return nil }
        var minutes: Int?
        if parts.count == 1 {
            minutes = Int(parts[0])
        } else if parts.count == 2, parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]), m < 60 {
            minutes = h * 60 + m
        }
        guard let minutes, (1...24 * 60).contains(minutes) else { return nil }
        return minutes
    }

    /// Asks for a custom length. The app is a menu bar agent, so bring it forward or the alert opens behind.
    /// Invalid input asks again, keeping what was typed so it can be fixed.
    static func askCustom(previous: String? = nil, label: String? = nil) {
        let alert = NSAlert()
        alert.messageText = label.map { "Remind me about “\($0)” in…" } ?? "Custom timer"
        alert.informativeText = previous.map { "“\($0)” isn't a time. Use minutes, like 20, or hours:minutes, like 1:30." }
            ?? "Minutes, like 20, or hours:minutes, like 1:30."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "20 or 1:30"
        field.stringValue = previous ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let minutes = parseMinutes(field.stringValue) {
            shared.start(minutes: minutes, label: label)
        } else {
            askCustom(previous: field.stringValue, label: label)
        }
    }
}
