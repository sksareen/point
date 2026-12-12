// The dot starts a conversation now and then: first thing in the day, after a long read, or when
// you seem to be drifting. One short line beside the pointer, written by Claude; hold the key and
// answer, and the answer continues as an Ask Point conversation. Ignore it and it fades, and Point
// waits longer before the next one. (When a focus session ends, Focus.swift asks its own question;
// a spoken answer to that is handled in CommandRunner.swift.)
//
// Off by default (Settings → Focus: "Let Point start a conversation").

import AppKit

final class Reachout {
    static let shared = Reachout()
    enum Kind: String { case morning, longRead = "long_read", drift }

    private static let key = "reachOut"
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key); shared.apply() }
    }
    /// Least time between two lines, before backing off for ignored ones.
    static var everyMinutes: Int {
        get { UserDefaults.standard.object(forKey: "reachOutEvery") as? Int ?? 45 }
        set { UserDefaults.standard.set(newValue, forKey: "reachOutEvery") }
    }
    static let replySeconds: TimeInterval = 120
    static let longReadMinutes: Double = 20

    private var ticker: Timer?
    private var observer: NSObjectProtocol?
    private var switches: [Date] = []
    private var reading: (url: URL, since: Date)?
    private var offeredReads: Set<String> = []
    private var writing = false
    private(set) var lastLine: String?
    private(set) var lastKind: Kind?
    /// Said yes to the line ("yes, let's"): what to do then, and a word for the toast.
    private var yes: (() -> String)?

    private var last: Date? {
        get { UserDefaults.standard.object(forKey: "reachOutLast") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "reachOutLast") }
    }
    private var ignored: Int {
        get { UserDefaults.standard.integer(forKey: "reachOutIgnored") }
        set { UserDefaults.standard.set(newValue, forKey: "reachOutIgnored") }
    }
    private var morningDay: String? {
        get { UserDefaults.standard.string(forKey: "reachOutMorning") }
        set { UserDefaults.standard.set(newValue, forKey: "reachOutMorning") }
    }

    func apply() {
        if Self.enabled, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.switches.append(Date())
                }
        } else if !Self.enabled {
            ticker?.invalidate(); ticker = nil
            if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            observer = nil
        }
    }

    /// The wait before the next line: doubled for each one ignored in a row, at most four hours.
    var gap: TimeInterval { min(4 * 3600, Double(Self.everyMinutes * 60) * pow(2, Double(min(ignored, 3)))) }

    var status: [String: Any] {
        ["on": Self.enabled, "dot_mood": CompanionDot.shared.mood.map { "\($0)" } ?? NSNull(), "last": last.map { Int(-$0.timeIntervalSinceNow) } ?? NSNull(), "ignored": ignored,
         "gap_minutes": Int(gap / 60), "line": lastLine ?? NSNull(), "kind": lastKind?.rawValue ?? NSNull(),
         "awaiting_reply": AskController.shared.awaitingReply, "switches_5min": switches.filter { $0 > Date() - 300 }.count,
         "reading_minutes": reading.map { Int(-$0.since.timeIntervalSinceNow / 60) } ?? NSNull()]
    }

    private func tick() {
        let now = Date()
        switches.removeAll { now.timeIntervalSince($0) > 1800 }
        // A line that got no answer: count it, so the next one waits longer.
        if AskController.shared.replyExpired() { ignored += 1 }
        trackReading(now)

        guard Self.enabled, !writing, present, !Offers.microphoneInUse, !FocusSession.shared.active,
              FocusSession.shared.asking == nil, !AskController.shared.isOpen, !AskController.shared.awaitingReply,
              Offers.shared.pending == nil else { return }
        guard last.map({ now.timeIntervalSince($0) >= gap }) ?? true else { return }

        if let kind = due(now) { reach(kind) }
    }

    private func due(_ now: Date) -> Kind? {
        let cal = Calendar.current
        let day = Self.day(now)
        if morningDay != day, (5..<13).contains(cal.component(.hour, from: now)) { return .morning }
        if let r = reading, now.timeIntervalSince(r.since) >= Self.longReadMinutes * 60, !offeredReads.contains(r.url.absoluteString) {
            return .longRead
        }
        // Drifting: lots of switching just now, after a steadier stretch before it.
        let recent = switches.filter { now.timeIntervalSince($0) <= 300 }.count
        let before = switches.filter { (300...1500).contains(now.timeIntervalSince($0)) }.count
        if recent >= 12, before <= 8, switches.first.map({ now.timeIntervalSince($0) >= 1200 }) ?? false { return .drift }
        return nil
    }

    /// The same PDF in front, minute after minute.
    private func trackReading(_ now: Date) {
        guard Self.enabled, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        guard let url = FrontDocument.document(of: app).url, FrontDocument.pdfSource(url) != nil else { reading = nil; return }
        if reading?.url != url { reading = (url, now) }
    }

    /// Someone is at the Mac: a key or the mouse in the last two minutes.
    private var present: Bool {
        let since = { (t: CGEventType) in CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) }
        return min(since(.keyDown), since(.mouseMoved), since(.leftMouseDown)) < 120
    }

    /// Start one now. `force` (testing): skip the waits.
    func reach(_ kind: Kind, force: Bool = false) {
        guard !writing else { return }
        writing = true
        let app = NSWorkspace.shared.frontmostApplication
        let doc = app.map { FrontDocument.document(of: $0) }
        let items = Array(Offers.openItems().prefix(5))
        let recent = switches.filter { Date().timeIntervalSince($0) <= 300 }.count
        let readMinutes = reading.map { Int(-$0.since.timeIntervalSinceNow / 60) } ?? 0
        var situation: String
        switch kind {
        case .morning:
            situation = "It is the first time they have used their Mac today (\(Self.clock(Date()))). Ask what the one thing to get done today is."
            if !items.isEmpty { situation += " Their open to-dos, top first: \(items.joined(separator: "; ")). You may name one." }
        case .longRead:
            situation = "They have been reading \"\(doc?.title ?? "a document")\" for \(max(readMinutes, 20)) minutes. Offer to pull out the main points, or to answer a question about it."
        case .drift:
            situation = "They switched apps \(recent) times in five minutes after a steadier stretch: likely drifting. Gently offer to pick one thing for the next 10 minutes."
            if let top = items.first { situation += " Their top open to-do: \(top)." }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let line = Self.write(situation) ?? Self.fallback(kind, items: items)
            DispatchQueue.main.async {
                self.writing = false
                guard force || (!Offers.microphoneInUse && !FocusSession.shared.active) else { return }
                self.last = Date()
                self.lastLine = line
                self.lastKind = kind
                switch kind {
                case .morning: self.morningDay = Self.day(Date())
                case .longRead: if let r = self.reading { self.offeredReads.insert(r.url.absoluteString) }
                case .drift: self.switches.removeAll()
                }
                self.yes = kind == .drift ? {
                    let task = Offers.openItems().first
                    FocusSession.shared.start(label: task, minutes: 10, fromList: task != nil)
                    return "Focus\(task.map { ": \($0)" } ?? "") · 10 min"
                } : nil
                AskController.shared.reachOut(line, about: app)
            }
        }
    }

    /// You answered: the waits go back to normal.
    func replied() { ignored = 0 }

    /// A plain yes to the line, when the line has a yes that does something (start 10 minutes).
    var hasYes: Bool { yes != nil && AskController.shared.awaitingReply }
    func takeYes() -> String? {
        guard let act = yes, AskController.shared.awaitingReply else { return nil }
        yes = nil
        replied()
        AskController.shared.replyHandled()
        return act()
    }

    /// One line from Claude, quickly; nil if that doesn't work out.
    static func write(_ situation: String) -> String? {
        guard let bin = Agents.claudeBinary else { return nil }
        let prompt = """
        You are Point, a small helper on the user's Mac, starting a conversation with them out of the blue. \
        Write ONE line, at most 110 characters, that they can answer out loud in a few words. Plain and direct, \
        like a friend who knows their work; no emoji, no "Hey!", no exclamation marks, no quotation marks. \
        End with a question. Reply with the line only.

        Situation: \(situation)
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-p", "--safe-mode", "--model", "haiku", "--no-session-persistence", "--tools", ""]
        p.currentDirectoryURL = Ask.pictures
        try? FileManager.default.createDirectory(at: Ask.pictures, withIntermediateDirectories: true)
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        do { try p.run() } catch { return nil }
        try? input.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
        try? input.fileHandleForWriting.close()
        guard finished.wait(timeout: .now() + 12) == .success else { p.terminate(); return nil }
        let text = (String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        guard p.terminationStatus == 0, (8...160).contains(text.count), !text.contains("\n") else { return nil }
        return text
    }

    static func fallback(_ kind: Kind, items: [String]) -> String {
        switch kind {
        case .morning: return items.first.map { "Morning. Is \($0) the one thing today, or something else?" } ?? "Morning. What's the one thing today?"
        case .longRead: return "You've been on this a while. Want the main points?"
        case .drift: return items.first.map { "Lot of switching. Ten minutes on \($0)?" } ?? "Lot of switching. Want to pick one thing for ten minutes?"
        }
    }

    private static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    private static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f.string(from: d)
    }
}
