// The first line of the menu bar menu: what Point is doing right now, and under it which build is
// running and when it was installed. Only the busiest thing shows. Clicking it opens that thing.
// It reads the other parts of Point and changes none of them.

import Cocoa

enum StatusLine {
    enum Kind { case busy, working, timer, idle }

    /// What Point is doing, busiest first.
    struct Now {
        let text: String
        let kind: Kind
        let open: () -> Void
    }

    /// The trigger key is held (or a loop is being drawn). Kept from RECORDING_CHANGED.
    private(set) static var listening = false

    static func start() {
        NotificationCenter.default.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { note in
            listening = (note.object as? Bool) ?? false
        }
    }

    static var now: Now {
        let hub = StickyNoteController.shared
        let meetings = MeetingsModel.shared
        if let id = meetings.current, let m = meetings.meetings.first(where: { $0.id == id }) {
            return Now(text: "Recording meeting · \(clock(Date().timeIntervalSince(m.started)))", kind: .busy) { hub.show(.meetings) }
        }
        if meetings.recording {
            return Now(text: "Recording meeting", kind: .busy) { hub.show(.meetings) }
        }
        if listening {
            return Now(text: "Listening…", kind: .busy) {}
        }
        let screen = ScreenRecorder.shared
        if screen.state == .recording || screen.state == .starting {
            return Now(text: "Screen recording · \(clock(Date().timeIntervalSince(screen.began)))", kind: .busy) {}
        }
        if screen.state == .saving {
            return Now(text: "Saving the screen recording…", kind: .working) {}
        }
        let ask = AskController.shared
        if ask.session?.busy == true {
            return Now(text: "Thinking about your question…", kind: .working) { hub.show(.chat) }
        }
        if ask.code?.busy == true {
            return Now(text: "Claude Code is working…", kind: .working) { hub.show(.chat) }
        }
        if meetings.meetings.contains(where: { $0.stage == .cleaning || $0.stage == .writing }) {
            return Now(text: "Writing up the meeting…", kind: .working) { hub.show(.meetings) }
        }
        let c = Countdown.shared
        if c.running {
            let what = FocusSession.shared.active ? "Focus" : (c.isStopwatch ? "Stopwatch" : (c.label ?? "Timer"))
            let time = c.isStopwatch ? c.displayText : "\(c.displayText) left"
            return Now(text: "\(what) · \(time)", kind: .timer) {}
        }
        return Now(text: "Ready · hold \(TriggerKey.current.symbol) to talk", kind: .idle) { hub.show() }
    }

    /// "Point 0.1.7 · build 412 · ddb90f4 · installed 2:41 PM"
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        var parts = ["Point \(info["CFBundleShortVersionString"] as? String ?? "?")"]
        // build.sh writes CFBundleVersion as "<commit count>.<short hash>[+dirty]".
        let build = info["CFBundleVersion"] as? String ?? ""
        if let dot = build.firstIndex(of: ".") {
            let count = build[..<dot]
            var sha = String(build[build.index(after: dot)...])
            let dirty = sha.hasSuffix("+dirty")
            if dirty { sha = String(sha.dropLast("+dirty".count)) }
            if count != "0" { parts.append("build \(count)") }
            if sha != "nogit" { parts.append(sha + (dirty ? " with local changes" : "")) }
            else if dirty { parts.append("local changes") }
        }
        if let installed = installedAt {
            let day = Calendar.current.isDateInToday(installed)
                ? installed.formatted(date: .omitted, time: .shortened)
                : installed.formatted(date: .abbreviated, time: .shortened)
            parts.append("installed \(day)")
        }
        return parts.joined(separator: " · ")
    }

    /// When build.sh made this copy (PointBuiltAt), else when the app binary was written.
    private static var installedAt: Date? {
        if let stamp = Bundle.main.infoDictionary?["PointBuiltAt"] as? String,
           let date = ISO8601DateFormatter().date(from: stamp) { return date }
        let exe = Bundle.main.executableURL?.path ?? ""
        return (try? FileManager.default.attributesOfItem(atPath: exe))?[.modificationDate] as? Date
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func color(_ kind: Kind) -> NSColor {
        switch kind {
        case .busy: return .systemRed
        case .working: return .systemBlue
        case .timer: return .secondaryLabelColor
        case .idle: return .systemGreen
        }
    }
}

/// The two menu items, kept current while the menu is open.
final class StatusLineMenu: NSObject, NSMenuDelegate {
    let lineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let versionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var ticker: Timer?
    private var current: StatusLine.Now?

    override init() {
        super.init()
        lineItem.target = self
        lineItem.action = #selector(openCurrent)
        versionItem.isEnabled = false
        StatusLine.start()   // drawn when the menu opens, once the rest of Point is up
    }

    func refresh() {
        let now = StatusLine.now
        current = now
        let dot = NSAttributedString(string: "●  ", attributes: [
            .foregroundColor: StatusLine.color(now.kind),
            .font: NSFont.menuFont(ofSize: 11),
            .baselineOffset: 1,
        ])
        let title = NSMutableAttributedString(attributedString: dot)
        title.append(NSAttributedString(string: now.text, attributes: [
            .font: NSFont.menuFont(ofSize: 0).withWeight(.semibold),
        ]))
        lineItem.attributedTitle = title
        versionItem.attributedTitle = NSAttributedString(string: StatusLine.version, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    @objc private func openCurrent() { current?.open() }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)   // ticks while the menu is tracking
        ticker = t
    }

    func menuDidClose(_ menu: NSMenu) {
        ticker?.invalidate()
        ticker = nil
    }
}

private extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
